import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/utils/ai_model_catalogue.dart';
import 'package:opennutritracker/core/utils/plaintext_destination_guard.dart';
import 'package:opennutritracker/features/add_meal/domain/meal_items_api.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';

/// Asks a model for food items through OpenRouter, which brokers the request
/// on to whichever provider actually serves it.
///
/// The sibling of [AnthropicMealItemsApi] rather than a branch inside it.
/// The two share a schema, a tool name and a set of prompts, and agree on
/// nothing else: tools are wrapped in a `function` object, images are a data
/// URI instead of a base64 source block, the parts of a message go in the
/// opposite order, tool arguments come back as a JSON *string*, and a failed
/// generation arrives as HTTP 200. Every one of those is a place a shared
/// class would need a provider check, and a class that is a chain of provider
/// checks is two classes with extra steps.
/// How hard the request insists on a tool call, which is the one thing the
/// OpenAI-compatible runtimes genuinely disagree about.
///
/// Measured in #733: only vLLM honours a named function. llama.cpp parses
/// `tool_choice` as a *string* and silently downgrades an object to `"auto"`
/// — no error, the forcing simply discarded. **Ollama has no such field at
/// all.** With one tool defined, `"required"` says what the app means
/// wherever it exists.
///
/// An explicit mode rather than an `if`, because this is a behavioural fork
/// and not a formatting one: it changes what the model is asked to do, and a
/// shared class is exactly where that would otherwise grow into a chain of
/// provider checks.
enum ToolChoiceMode {
  /// `{"type": "function", "function": {"name": ...}}`.
  namedFunction,

  /// `"required"` — any tool, and there is only one.
  anyTool,

  /// Omitted. The model may answer in prose, which surfaces as the existing
  /// *no tool call* failure rather than as a wrong number.
  unforced,
}

/// The facts that are true only when OpenRouter is in the path.
///
/// Grouped rather than passed as three parameters because they are one
/// thing: the routing block, the metadata header and the pin check all exist
/// to constrain and then verify a **broker**. Pointed at a machine in the
/// user's house there is no broker, and a request asserting
/// `data_collection: "deny"` to their own server is a claim the app cannot
/// mean.
class OpenRouterBroker {
  /// Providers this request may be served by, or null to let OpenRouter
  /// route freely.
  ///
  /// When set, fallbacks are switched off, so the provider named in the app
  /// is the provider that served the request — guaranteed rather than
  /// likely. That matters because a model slug does not name its provider: a
  /// probe of `anthropic/claude-haiku-4.5` with no pin was served by Amazon
  /// Bedrock on all three attempts.
  final List<String>? providers;

  const OpenRouterBroker({this.providers});
}

/// Asks a model for food items over the OpenAI-compatible wire format.
///
/// One class for OpenRouter **and** for a server the user runs, because #733
/// measured that everything below the wire format is byte-identical across
/// OpenRouter, Ollama, LM Studio, llama.cpp and vLLM: the tool wrapper, the
/// data-URI image, arguments-as-a-string, and every guarantee enforced in
/// Dart afterwards. Only *policy* differs, and policy is what a parameter is
/// for.
///
/// That is the opposite of the split from [AnthropicMealItemsApi], which
/// exists because those two agree on nothing about shape.
class OpenAiCompatibleMealItemsApi implements MealItemsApi {
  static final _log = Logger('OpenAiCompatibleMealItemsApi');

  static final openRouterEndpoint = Uri.parse(
    'https://openrouter.ai/api/v1/chat/completions',
  );

  static const _maxTokens = 1024;

  static const defaultTimeout = Duration(seconds: 45);

  final http.Client _client;

  /// Null when the destination wants no credential, which is the normal state
  /// for a locally-run server. No `authorization` header is sent then — the
  /// runtimes ignore a stray one, but sending a bearer token to a machine
  /// that never asked for one is not something to do by accident.
  final String Function()? _apiKey;

  /// Where the request goes. A field rather than a constant, which is the
  /// whole of what makes a user-supplied server reachable.
  final Uri endpoint;

  /// Null when nothing is brokering the request.
  final OpenRouterBroker? broker;

  final ToolChoiceMode toolChoice;

  /// OpenRouter's `reasoning.enabled: false`, for a model that thinks by
  /// default and refuses a forced call while it does.
  final bool reasoningOff;

  /// What a status code means here. A parameter because the same number does
  /// not mean the same thing to every destination — #695 — and a local
  /// runtime's 404 is "that model is not pulled", not "that model was
  /// retired".
  final MealInterpreterFailure Function(int statusCode) failureFor;

  /// What an error body says that its status does not, or null to leave it
  /// to [failureFor].
  ///
  /// Null unless a destination needs it. Google answers a bad Gemini key
  /// with a **400**, the status [failureFor] reads as a rejected request, and
  /// only the body's `API_KEY_INVALID` tells the two apart (#1257).
  final MealInterpreterFailure? Function(String body)? failureFromBody;

  /// No default. Which model is fit for this is a curation question with an
  /// answer that will change, and a constant here would quietly become that
  /// answer.
  final String model;

  final Duration timeout;

  /// What running out of [timeout] means here.
  ///
  /// A parameter for the same reason [failureFor] is one: the fact is
  /// identical everywhere — the client stopped waiting — and what the user
  /// should do about it is not. Missing a 20s budget at a hosted API is a
  /// blip, and [MealInterpreterFailure.transient] correctly says "try
  /// again". Missing a 120s budget at a machine in the user's house is not,
  /// and #774 measured what the wrong answer costs: two of three requests to
  /// a real Ollama failed on a cold model load, and every one of them told
  /// the user to go and check a connection that was working.
  ///
  /// Defaults to [MealInterpreterFailure.transient] so the hosted three keep
  /// the behaviour that was deliberate for them.
  final MealInterpreterFailure timeoutFailure;

  OpenAiCompatibleMealItemsApi(
    this._client,
    this._apiKey, {
    required this.model,
    required this.endpoint,
    this.broker,
    this.toolChoice = ToolChoiceMode.namedFunction,
    this.failureFor = openRouterFailureFor,
    this.failureFromBody,
    this.timeout = defaultTimeout,
    this.timeoutFailure = MealInterpreterFailure.transient,
    this.reasoningOff = false,
  });

  /// The OpenRouter configuration, named so call sites read as intent rather
  /// than as five arguments.
  factory OpenAiCompatibleMealItemsApi.openRouter(
    http.Client client,
    String Function() apiKey, {
    required String model,
    List<String>? providers,
    Duration timeout = defaultTimeout,
    AiToolCall toolCall = AiToolCall.forced,
  }) => OpenAiCompatibleMealItemsApi(
    client,
    apiKey,
    model: model,
    endpoint: openRouterEndpoint,
    broker: OpenRouterBroker(providers: providers),
    timeout: timeout,
    toolChoice: toolCall == AiToolCall.auto
        ? ToolChoiceMode.unforced
        : ToolChoiceMode.namedFunction,
    reasoningOff: toolCall == AiToolCall.forcedThinkingOff,
  );

  static const _jsonFallbackInstruction =
      '\n\nOutput ONLY a valid JSON object with no extra text: '
      '{"items": [{"query": "食物名称", "quantity": 180, "unit": "g"}]}. '
      'Use "g" or "ml" for estimated weight/volume, or integer "quantity" without "unit" for countable items. '
      'If no food is visible, return {"items": []}.';

  @override
  Future<MealTextParseResult> requestItems({
    required MealContent content,
    required String system,
  }) async {
    final budget = Stopwatch()..start();
    try {
      return await _sendRequest(
        budget: budget,
        content: content,
        system: system,
        useTools: true,
      );
    } on MealInterpreterException catch (e) {
      // 许多国产视觉模型（通义千问 VL / 智谱 GLM-4V / 豆包 / 硅基流动 / Ollama）
      // 在带图请求里传 tools/tool_choice 会返回 400/404/422 或不返回 tool_calls；
      // 此时自动降级为「纯 JSON 文本输出模式」重试一次，避免误判为不支持拍照。
      final canFallbackToPlainJson =
          e.failure == MealInterpreterFailure.unsupported ||
          (content is MealPhotoContent &&
              (e.statusCode == 400 ||
                  e.statusCode == 404 ||
                  e.statusCode == 422));
      if (!canFallbackToPlainJson) rethrow;
      _log.info('Retrying without tools in plain JSON mode (${e.reason})');
      return _sendRequest(
        content: content,
        system: '$system$_jsonFallbackInstruction',
        budget: budget,
        useTools: false,
      );
    }
  }

  Future<MealTextParseResult> _sendRequest({
    required MealContent content,
    required String system,
    required Stopwatch budget,
    required bool useTools,
  }) async {
    final body = jsonEncode({
      'model': model,
      // An unforced model may think first, which the budget has to hold;
      // one that must not think is told so.
      'max_tokens': toolChoice == ToolChoiceMode.unforced && broker != null
          ? 4 * _maxTokens
          : _maxTokens,
      if (reasoningOff) 'reasoning': {'enabled': false},
      // No top-level `system` field here: the OpenAI-compatible shape wants
      // it as the first message.
      'messages': [
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': _contentJson(content)},
      ],
      if (useTools) ...{
        'tools': [
          {
            'type': 'function',
            'function': {
              'name': mealItemsToolName,
              'description': mealItemsToolDescription,
              'parameters': mealItemsToolSchema,
            },
          },
        ],
        if (toolChoice == ToolChoiceMode.namedFunction)
          'tool_choice': {
            'type': 'function',
            'function': {'name': mealItemsToolName},
          }
        else if (toolChoice == ToolChoiceMode.anyTool)
          'tool_choice': 'required',
      },
      if (broker != null) 'provider': {
        if (useTools && !reasoningOff) 'require_parameters': true,
        'data_collection': 'deny',
        if (broker?.providers case final only?) ...{
          'only': only,
          'allow_fallbacks': false,
        },
      },
    });

    final http.Response response;
    try {
      final remaining = timeout - budget.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('budget exhausted');
      response = await _client
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              if (_apiKey?.call() case final key? when key.isNotEmpty)
                'authorization': 'Bearer $key',
              // Opts the reply into `openrouter_metadata`, which names the
              // provider that actually served the request. Without it the
              // response says nothing about who received the payload, and a
              // project that invites you to verify its destination list
              // cannot be structurally unable to name one. Meaningless to a
              // server the user runs, so it is not sent there.
              if (broker != null) 'x-openrouter-metadata': 'enabled',
              // Deliberately no HTTP-Referer or X-Title. Those are
              // OpenRouter's app-attribution headers and they put the app on
              // a public leaderboard, which is not something to opt a user
              // into as a side effect of them saving a key.
            },
            body: body,
          )
          .timeout(remaining);
    } on InsecureDestinationException {
      // Ahead of the catch-all, which would report this as `transient` and
      // send the user to check a connection the app deliberately never
      // opened. The host is not logged: it is the address of a machine in
      // somebody's house, and this exception is raised on requests that may
      // carry a photograph of their dinner.
      _log.warning('Refused a plaintext request to a public address');
      throw const MealInterpreterException(
        'plaintext to a public address',
        failure: MealInterpreterFailure.insecureDestination,
      );
    } on TimeoutException {
      // Ahead of the catch-all below, which is the whole point: until #774
      // this arrived here as an ordinary socket failure and was reported as
      // `transient` along with everything else, so a model that was merely
      // still loading was indistinguishable from a network that had dropped.
      _log.info('Interpreter call exceeded ${timeout.inSeconds}s');
      throw MealInterpreterException(
        'request timed out',
        failure: timeoutFailure,
      );
    } catch (e) {
      // Not logging `e`, for the same reason as the Anthropic client: a
      // socket error can carry part of the payload, and on the photo path
      // that payload is the photograph.
      throw const MealInterpreterException('request failed');
    }

    if (response.statusCode != 200) {
      _log.warning('Interpreter call failed with ${response.statusCode}');
      throw MealInterpreterException(
        'provider returned ${response.statusCode}',
        failure:
            failureFromBody?.call(response.body) ??
            failureFor(response.statusCode),
        statusCode: response.statusCode,
      );
    }

    final Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const MealInterpreterException('malformed response');
    }

    _warnIfThePinDidNotHold(decoded);

    return validateParsedMealItems(
      _itemsFrom(decoded),
      // Only the typed path corroborates: a photograph states no units at
      // all, and its own counts-only filter already drops them.
      statedIn: content is MealTextContent ? content.text : null,
    );
  }

  /// Checks that the provider named in the app is the one that answered.
  ///
  /// Settings states the serving vendor as a guarantee rather than a guess,
  /// and `only` + `allow_fallbacks: false` is what earns that word. This is
  /// the only way to find out at runtime whether it held — otherwise the app
  /// makes a claim about where a photograph went and never once checks it.
  ///
  /// Logged, never thrown. The reply is a valid answer to the user's
  /// question, and costing them their meal entry over a routing discrepancy
  /// would be a worse outcome than the discrepancy. The metadata is also
  /// absent on cache hits and on failures that never reached the router, so
  /// absence is not a finding.
  void _warnIfThePinDidNotHold(Map<String, dynamic> decoded) {
    final pinned = broker?.providers;
    if (pinned == null) return;

    final metadata = decoded['openrouter_metadata'];
    final endpoints = metadata is Map ? metadata['endpoints'] : null;
    final available = endpoints is Map ? endpoints['available'] : null;
    if (available is! List) return;

    for (final endpoint in available) {
      if (endpoint is! Map || endpoint['selected'] != true) continue;
      final servedBy = endpoint['provider'];
      if (servedBy is! String) continue;

      // Case-insensitive because the metadata names a provider in display
      // form ("Anthropic") while the pin is a slug ("anthropic"). That is a
      // heuristic and it can mismatch for a vendor whose display name is not
      // its slug — acceptable when the only consequence is a log line.
      final held = pinned.any(
        (provider) => provider.toLowerCase() == servedBy.toLowerCase(),
      );
      if (!held) _log.warning('Pinned to $pinned but served by $servedBy');
      return;
    }
  }

  /// OpenRouter's message content. **Text before image**, which its own image
  /// documentation recommends — and the opposite of what the Anthropic client
  /// sends, which is the clearest single reason these are two classes.
  Object _contentJson(MealContent content) => switch (content) {
    MealTextContent(:final text) => text,
    MealPhotoContent(:final mediaType, :final base64Data) => [
      {'type': 'text', 'text': mealPhotoContentPrompt},
      {
        'type': 'image_url',
        'image_url': {'url': 'data:$mediaType;base64,$base64Data'},
      },
    ],
  };

  /// Pulls the tool arguments out of the reply.
  ///
  /// Two shapes here that the Anthropic client does not have to think about.
  /// A generation that failed part-way through arrives as **HTTP 200** with
  /// `finish_reason: "error"` and the real status inside the choice, so the
  /// status line alone cannot be trusted. And `arguments` is a JSON string
  /// rather than an object, so it is decoded a second time.
  List<ParsedMealItem> _itemsFrom(Map<String, dynamic> decoded) {
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const MealInterpreterException('response has no choices');
    }

    final choice = choices.first;
    if (choice is! Map) {
      throw const MealInterpreterException('response has no choices');
    }

    _throwIfFailedGeneration(choice);

    final message = choice['message'];
    final toolCalls = message is Map ? message['tool_calls'] : null;
    if (toolCalls is List) {
      for (final call in toolCalls) {
        if (call is! Map) continue;
        final function = call['function'];
        if (function is! Map) continue;
        if (function['name'] != mealItemsToolName) continue;

        return mealItemsFromJson(_argumentsFrom(function['arguments']));
      }
    }

    // 兼容未走 tool_calls、直接在 message.content 返回 JSON 的视觉模型
    final rawContent = message is Map ? message['content'] : null;
    final fromContent = _tryItemsFromContent(rawContent);
    if (fromContent != null) return fromContent;

    throw MealInterpreterException(
      'response has no tool call',
      failure: MealInterpreterFailure.unsupported,
    );
  }

  List<ParsedMealItem>? _tryItemsFromContent(Object? rawContent) {
    String text;
    if (rawContent is String) {
      text = rawContent;
    } else if (rawContent is List) {
      text = rawContent
          .whereType<Map>()
          .map((e) => e['text']?.toString() ?? '')
          .join('\n');
    } else {
      return null;
    }
    var cleaned = text.trim();
    if (cleaned.isEmpty) return null;
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(cleaned);
    if (fence != null) {
      cleaned = fence.group(1)!.trim();
    }
    // 尝试提取最外层 JSON 对象或数组
    final objStart = cleaned.indexOf('{');
    final objEnd = cleaned.lastIndexOf('}');
    final arrStart = cleaned.indexOf('[');
    final arrEnd = cleaned.lastIndexOf(']');
    String? candidate;
    if (objStart != -1 && objEnd > objStart &&
        (arrStart == -1 || objStart < arrStart)) {
      candidate = cleaned.substring(objStart, objEnd + 1);
    } else if (arrStart != -1 && arrEnd > arrStart) {
      candidate = cleaned.substring(arrStart, arrEnd + 1);
    }
    if (candidate == null) return null;
    try {
      final parsed = jsonDecode(candidate);
      if (parsed is Map && parsed['items'] is List) {
        return mealItemsFromJson(parsed['items']);
      }
      if (parsed is List) {
        return mealItemsFromJson(parsed);
      }
    } catch (_) {}
    return null;
  }

  /// A 200 that is not a success.
  ///
  /// The embedded code is carried out as the exception's status so the whole
  /// taxonomy — auth, rejected request, capability refusal, transient — works
  /// the same for a failure that arrived this way as for one that arrived on
  /// the status line. A caller should not have to know which envelope its
  /// provider used to report a rate limit.
  void _throwIfFailedGeneration(Map<dynamic, dynamic> choice) {
    if (choice['finish_reason'] != 'error') return;

    final error = choice['error'];
    final code = error is Map ? error['code'] : null;
    _log.warning('Interpreter generation failed with $code');
    throw MealInterpreterException(
      'generation failed',
      failure: code is int
          ? failureFor(code)
          : MealInterpreterFailure.transient,
      statusCode: code is int ? code : null,
    );
  }

  /// What OpenRouter's status codes mean here.
  ///
  /// Lives in this client rather than on [MealInterpreterException] because
  /// the same number does not mean the same thing to every provider, and a
  /// shared reading of it would have to be right for all of them at once.
  ///
  /// **404 was probed, not assumed.** With `provider.require_parameters`
  /// set, OpenRouter answered 404 for both "No endpoints found that support
  /// image input" and "No endpoints found that can handle the requested
  /// parameters". Neither improves on a retry and neither is anything to do
  /// with the connection, so both must be told apart from a transient
  /// failure — otherwise the user is sent to check their network forever
  /// over a choice they made in settings.
  ///
  /// 400 is a rejected request for the same measured reason as on the direct
  /// client: a corpus of real photographs found JPEGs carrying Adobe APP14
  /// markers refused with a 400 every time, while the same picture re-encoded
  /// went through.
  static MealInterpreterFailure openRouterFailureFor(int statusCode) =>
      switch (statusCode) {
        401 => MealInterpreterFailure.auth,
        // **403 is not auth here**, unlike on the direct client, where it is
        // `permission_error`. OpenRouter documents 403 as a guardrail block
        // or moderation flag, so treating it as a credential problem tells a
        // user whose photo tripped a filter to go and check a key that works.
        // It is the request being refused, which is what `rejected` means —
        // and on the photo path "try another photo" is the right advice.
        400 || 403 || 422 => MealInterpreterFailure.rejected,
        // `payment_required`: "Your account or API key has insufficient
        // credits." Separate from the 429 below, `rate_limit_exceeded`,
        // which clears on its own where this one does not.
        402 => MealInterpreterFailure.billing,
        404 => MealInterpreterFailure.unsupported,
        _ => MealInterpreterFailure.transient,
      };

  /// `arguments` is documented as a string of JSON. An object is accepted too
  /// rather than failing a reply that is otherwise exactly right — some
  /// providers send one, and the schema is enforced either way.
  Object? _argumentsFrom(Object? arguments) {
    final Object? decoded;
    if (arguments is String) {
      try {
        decoded = jsonDecode(arguments);
      } catch (_) {
        throw const MealInterpreterException(
          'tool call has malformed arguments',
        );
      }
    } else {
      decoded = arguments;
    }

    return decoded is Map ? decoded['items'] : null;
  }
}
