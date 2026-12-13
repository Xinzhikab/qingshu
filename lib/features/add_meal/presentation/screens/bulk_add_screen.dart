import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/add_meal/data/ai_meal_nutrition_estimator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/util/meal_addon_selection.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/add_meal/data/recent_bulk_text_store.dart';
import 'package:opennutritracker/features/add_meal/util/chinese_meal_text.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/food_cover_avatar.dart';
import 'dart:convert';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';
import 'dart:math' as math;

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:logging/logging.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/features/add_meal/presentation/log_tray.dart';
import 'package:opennutritracker/core/utils/navigation_predicates.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/run_ai_endpoint_probe_usecase.dart';
import 'package:opennutritracker/core/utils/ai_model_catalogue.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/domain/meal_photo_interpreter.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/read_meal_text_usecase.dart';
import 'package:opennutritracker/features/add_meal/presentation/bloc/bulk_add_bloc.dart';
import 'package:opennutritracker/features/add_meal/util/meal_photo_encoder.dart';
import 'package:opennutritracker/features/add_meal/util/portion_label.dart';
import 'package:opennutritracker/features/add_meal/util/portion_unit.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';
import 'package:opennutritracker/features/add_meal/presentation/voice/voice_input_button.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/own_server_wait_indicator.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/quick_add_bottom_sheet.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/meal_detail/util/meal_quantity_converter.dart';
import 'package:opennutritracker/features/settings/settings_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

class BulkAddScreenArguments {
  final IntakeTypeEntity intakeTypeEntity;
  final DateTime day;
  final bool usesImperialUnits;

  /// A description typed on the add-food screen. Matched as soon as the
  /// screen opens, so the user lands on the rows rather than on a second
  /// copy of the field they just filled in.
  final String? initialText;

  /// Opened from the Snap meal tile: go straight to the camera/gallery picker,
  /// or to the AI setup when no model that can read a photo is configured yet.
  final bool startWithPhoto;

  /// Optional path to an already-saved meal photo (e.g. from "先拍后记"),
  /// sent straight to AI recognition without re-picking.
  final String? initialPhotoPath;
  final String? pendingPhotoId;

  /// The add-food screen's "To log" list. With one, the button puts the
  /// checked rows on it and returns there instead of logging them.
  final LogTray? logTray;

  const BulkAddScreenArguments(
    this.intakeTypeEntity,
    this.day,
    this.usesImperialUnits, {
    this.initialText,
    this.startWithPhoto = false,
    this.initialPhotoPath,
    this.pendingPhotoId,
    this.logTray,
  });
}

/// Type a whole meal, confirm what it matched, log it in one go.
///
/// **The confirmation step is not optional.** It exists so nothing reaches
/// the diary that the user has not looked at. Tier 0 resolves everything
/// against the food database and invents no numbers, so today that is a
/// correctness concern; once a model tier lands it also becomes the human
/// review that AI Act Art. 50(4) and both providers' usage policies expect.
/// See #599 before removing it.
class BulkAddScreen extends StatefulWidget {
  const BulkAddScreen({super.key});

  @override
  State<BulkAddScreen> createState() => _BulkAddScreenState();
}

class _BulkAddScreenState extends State<BulkAddScreen> {
  final _log = Logger('BulkAddScreen');
  final _bloc = locator<BulkAddBloc>();
  final _textFocus = FocusNode();
  final _textController = TextEditingController();
  final _voice = GlobalKey<VoiceInputButtonState>();

  /// One controller per row, keyed by row index and rebuilt whenever a new
  /// parse produces a different set of rows.
  final _amountControllers = <int, TextEditingController>{};

  /// What the last submit attempt refused, keyed by index into
  /// `BulkAddLoadedState.rows`.
  ///
  /// Held here rather than derived in `build` because a row is only wrong
  /// once it has been asked for: `BulkAddRow.amountText` is text so that a
  /// field mid-edit ("", "1,") is not marked while it is being typed. The
  /// map is what makes every bad row visible at once — the check refuses the
  /// whole batch, so reporting one at a time asks the user to resubmit for
  /// each. #1013.
  final _quantityErrors = <int, BulkAddQuantityError>{};
  MealPhoto? _lastPhoto;
  String? _pendingId;
  Uint8List? get _lastPhotoBytes => _lastPhoto?.bytes;

  /// Whether the photo action is offered at all. Held rather than resolved
  /// inside `build` — a future rebuilt on every frame would re-read the
  /// keystore continuously for an answer that changes only when the user
  /// visits settings. It is re-read when they come back from there, and only
  /// then; see [_openSettings].
  /// **Both halves are load-bearing, and neither implies the other.**
  ///
  /// Found on a Pixel 6: with a server the user runs configured, the feature
  /// *is* enabled, so the camera icon appeared — and did nothing, because
  /// nothing had established that the model on the other end can see. A
  /// button that is present and inert is worse than one that is absent.
  ///
  /// The destination alone is not the answer either. It resolves for an
  /// install that has never opened settings: nothing stored reads as
  /// Anthropic (#688), and an absent model id falls back to the list's first
  /// entry — so gating on it alone offered the camera to every user with no
  /// key at all, and to every user who had deliberately switched the feature
  /// off.
  late Future<bool> _photoAvailable = _resolvePhotoAvailable();

  Future<bool> _resolvePhotoAvailable() async {
    if (!await locator<AiCredentialStorage>().isEnabled()) return false;
    return await _photoDestination != null;
  }

  /// Whether to offer the model at all, for someone who has never set it up.
  ///
  /// Asked of *every* provider rather than the active one. `readSummary`'s
  /// `configured` speaks only for whichever provider is selected, so a user
  /// holding a key for one of the other three would be invited to set up
  /// something they set up last week — an app that does not know its own
  /// configuration.
  ///
  /// Deliberately **not** gated on `isEnabled`. A user who paused the feature
  /// has not failed to discover it, and this line exists for discovery. The
  /// rule is one sentence: it shows only for someone who has configured
  /// nothing. #844.
  ///
  /// And not to someone who hid the AI features (#1518): they have found
  /// it, and asked not to be offered it.
  late Future<bool> _modelUnknown = _resolveModelUnknown();

  Future<bool> _resolveModelUnknown() async {
    final storage = locator<AiCredentialStorage>();
    if (await storage.isHidden()) return false;
    return !await storage.hasAnyUsableProvider();
  }

  /// Where a photo would actually go, **and the name the sheet gives it**.
  ///
  /// The sheet below is the last moment the user can decline, so it has to
  /// name the real destination — it named Anthropic unconditionally until a
  /// Pixel 6 showed it saying so while OpenRouter was selected.
  ///
  /// The name is one field rather than two because there is one question:
  /// *who is at the far end?* For the three providers reached at a
  /// compiled-in endpoint that is a company, taken from the curated model's
  /// [AiModel.servedBy]; for a server the user runs there is no company to
  /// name and the only honest answer is **the address they configured**,
  /// which is what #736 settled and what #781 makes this record able to
  /// express. Two of the four sentences carry the name inside themselves
  /// rather than as a placeholder, which does not make the field less true
  /// for them.
  ///
  /// Deliberately not `readSelection()`: that carries the API key, and
  /// nothing in the widget layer has any business holding it.
  /// Null when the stored provider is a name this build does not know. The
  /// sheet cannot name a destination it cannot identify, so it does not open
  /// — the same outcome as a provider with no key, and the point of #753.
  late Future<({AiProvider provider, String name})?> _photoDestination =
      _resolvePhotoDestination();

  Future<({AiProvider provider, String name})?>
  _resolvePhotoDestination() async {
    final storage = locator<AiCredentialStorage>();
    final provider = await storage.activeProvider();
    if (provider == null) return null;
    if (provider == AiProvider.ownServer) {
      return await _ownServerDestination(storage);
    }
    final model = AiModelCatalogue.resolve(
      provider,
      await storage.readModel(provider: provider),
    );
    if (model == null) return null;
    return (provider: provider, name: model.servedBy);
  }

  /// A server the user runs, **only once a photo probe has passed against the
  /// pair currently configured** — and null otherwise.
  ///
  /// The stored pass is the whole gate (#735). There is no curated list here
  /// and no behavioural screen the project can run against a machine it has
  /// never seen, so the app's own setup-time test is what stands in for one;
  /// and unlike the text path there is nothing underneath a photo to fall
  /// back to, so offering the camera to a model that cannot see is offering a
  /// dead end. [AiCredentialStorage.writeEndpoint] and
  /// [AiCredentialStorage.writeModel] each discard the record when their
  /// value changes, so a pass read here can only describe the address and
  /// model in use right now.
  ///
  /// A missing host is a second, independent null: the sheet's whole job for
  /// this provider is to say the address out loud, and it cannot do that from
  /// text that is not one.
  Future<({AiProvider provider, String name})?> _ownServerDestination(
    AiCredentialStorage storage,
  ) async {
    const provider = AiProvider.ownServer;
    final probe = await storage.readProbe(provider: provider);
    if (probe.photo != AiCapability.passed) return null;
    final endpoint = await storage.readEndpoint(provider: provider);
    if (endpoint == null) return null;
    final host = AiCredentialStorage.displayHost(endpoint);
    if (host == null) return null;
    return (provider: provider, name: host);
  }

  /// Whether a read from this screen waits on a server the user runs.
  ///
  /// Decides which loading state is drawn. The bloc cannot say: it hands the
  /// line to `ReadMealTextUseCase`, which reads the selection itself and
  /// never reports which provider it chose — and the loading state is
  /// emitted *before* that read, deliberately, so a screen that does nothing
  /// for two seconds does not read as broken. Asked of the keystore here
  /// instead, in the same way and for the same reasons as the answers above:
  /// once, and again after Settings, which is the only place it can change.
  ///
  /// `enabled` and not only the provider, because a paused feature takes the
  /// parser path and answers at once — a two-minute wait drawn for that
  /// would describe a request never sent. Hosted providers keep the bare
  /// spinner; they answer in seconds and the sentence about a model loading
  /// would be noise there (#1148).
  late Future<bool> _waitsOnOwnServer = _resolveWaitsOnOwnServer();

  Future<bool> _resolveWaitsOnOwnServer() async {
    final summary = await locator<AiCredentialStorage>().readSummary();
    return summary.enabled && summary.provider == AiProvider.ownServer;
  }

  Map<String, FoodLibraryItem> _addonFoods = {};
  final _addonSelections =
      <
        ParsedMealItem,
        ({String code, FoodAddonOption? addon, double multiplier})
      >{};
  final _estimating = <ParsedMealItem>{};
  StreamSubscription<BulkAddState>? _historySubscription;
  List<String> _recent = [];
  IntakeTypeEntity? _selectedMealType;
  late BulkAddScreenArguments _args;
  bool _submitting = false;

  /// Whether the entry point in [_args] has been acted on. Dependencies can
  /// change more than once over the screen's life, and a second camera or a
  /// second search would replace whatever the user has done since.
  bool _startHandled = false;

  /// Opens settings, and re-reads the three answers above once it pops.
  ///
  /// Every route out of this screen that can change them comes through here,
  /// which is what makes "resolved once" safe. Without it the first run of
  /// the feature ends with the feature missing: a new user follows the hint
  /// below, configures a provider, comes back — and the camera is still
  /// hidden, because the screen is still holding the answers it computed
  /// before they left. #992.
  ///
  /// Re-read on the pop rather than on every rebuild: the keystore is the
  /// only thing that can have changed, and only a visit to settings can have
  /// changed it.
  Future<void> _openSettings({SettingsScreenArguments? arguments}) async {
    await Navigator.of(
      context,
    ).pushNamed(NavigationOptions.settingsRoute, arguments: arguments);
    if (!mounted) return;
    _resolveAiAnswers();
    await _resolveAgainWhenProbeLands();
  }

  void _resolveAiAnswers() {
    setState(() {
      // Destination first: the availability answer awaits this field.
      _photoDestination = _resolvePhotoDestination();
      _photoAvailable = _resolvePhotoAvailable();
      _modelUnknown = _resolveModelUnknown();
      _waitsOnOwnServer = _resolveWaitsOnOwnServer();
    });
  }

  /// A second trigger, for the one answer that is not ready when the user
  /// comes back. #1089.
  ///
  /// Saving an own-server address starts a capability probe **without
  /// awaiting it**, and it takes long enough that returning promptly reads
  /// the verdict as `unknown`. `_ownServerDestination` requires
  /// `photo == passed`, so the camera stays hidden — and the route pop was
  /// the only thing that would have re-read it, and has already happened.
  ///
  /// The waiting itself is deliberate and stays: the camera is offered only
  /// once a photograph has actually been read (#735). What was missing is
  /// that nothing told the screen the verdict had arrived.
  ///
  /// Own-server only, because it is the only provider whose availability
  /// depends on a probe. `current` is null between one probe finishing and
  /// its replacement registering — two keystore reads wide, documented on
  /// the runner — and this returns rather than polling: the answer it would
  /// have waited for is already stored, so the re-resolve above read it.
  Future<void> _resolveAgainWhenProbeLands() async {
    const provider = AiProvider.ownServer;
    if (await locator<AiCredentialStorage>().activeProvider() != provider) {
      return;
    }

    final running = locator<AiEndpointProbeRunner>().current(provider);
    if (running == null) return;

    await running;
    if (!mounted) return;
    _resolveAiAnswers();
  }

  @override
  void didChangeDependencies() {
    if (!_startHandled) {
      _historySubscription = _bloc.stream.listen((state) {
        if (state is BulkAddLoadedState &&
            state.rows.isNotEmpty &&
            state.parseErrors.isEmpty &&
            state.source != BulkAddReadSource.photo) {
          unawaited(
            RecentBulkTextStore.save(_textController.text)
                .then((_) async {
                  final recent = await RecentBulkTextStore.load();
                  if (mounted) setState(() => _recent = recent);
                })
                .catchError((Object _) {}),
          );
        }
      });
      unawaited(
        CnFoodDataSource.instance
            .getCustomFoods()
            .then((items) {
              if (mounted) {
                setState(
                  () => _addonFoods = {for (final item in items) item.id: item},
                );
              }
            })
            .catchError((Object _) {}),
      );
      unawaited(
        FoodVisualLookup.prewarmVisualIndex().catchError((Object _) {}),
      );
      unawaited(
        RecentBulkTextStore.load()
            .then((items) {
              if (mounted) setState(() => _recent = items);
            })
            .catchError((Object _) {}),
      );
    }
    super.didChangeDependencies();
    _args =
        ModalRoute.of(context)!.settings.arguments as BulkAddScreenArguments;
    _selectedMealType ??= _args.intakeTypeEntity;
    if (!_startHandled) {
      _startHandled = true;
      final initialText = _args.initialText;
      if (initialText != null && initialText.trim().isNotEmpty) {
        _textController.text = initialText;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onParsePressed();
        });
      } else if (_args.initialPhotoPath != null &&
          _args.initialPhotoPath!.trim().isNotEmpty) {
        final path = _args.initialPhotoPath!;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_startWithSavedPhoto(path)),
        );
      } else if (_args.startWithPhoto) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_startWithPhoto()),
        );
      }
    }
  }

  Future<void> _startWithSavedPhoto(String photoPath) async {
    if (!mounted) return;
    if (await locator<AiCredentialStorage>().isHidden()) return;
    if (!await _photoAvailable) {
      if (!mounted) return;
      await _openSettings(
        arguments: const SettingsScreenArguments(openAiAssist: true),
      );
      if (!mounted || !await _photoAvailable) return;
    }
    if (!mounted) return;
    final destination = await _photoDestination;
    if (!mounted || destination == null) return;
    final MealPhoto? photo;
    try {
      photo = await MealPhotoEncoder.encode(
        photoPath,
        format: MealPhotoFormat.forProvider(destination.provider),
      );
    } catch (e, stackTrace) {
      _log.warning('Encoding saved meal photo failed', e, stackTrace);
      if (!mounted) return;
      _bloc.add(const ReadMealPhotoFailedEvent(BulkAddPhotoError.unreadable));
      return;
    }
    if (!mounted) return;
    if (photo == null) {
      _bloc.add(const ReadMealPhotoFailedEvent(BulkAddPhotoError.unreadable));
      return;
    }
    _pendingId = _args.pendingPhotoId;
    setState(() => _lastPhoto = photo);
    _resetAmountControllers();
    _bloc.add(
      ReadMealPhotoEvent(
        photo: photo,
        localeCode: Localizations.localeOf(context).languageCode,
        usesImperialUnits: _args.usesImperialUnits,
      ),
    );
  }

  /// The Snap meal tile's way in. Offered to everyone, so it has to have
  /// somewhere to go for a user with no model: the same AI dialog the
  /// failure notices open, and the camera after it once a model that can
  /// see is set up. Backing out of the dialog leaves them here, where they
  /// can still type the meal instead.
  Future<void> _startWithPhoto() async {
    if (!mounted) return;
    // No tile leads here while the AI features are hidden (#1518), and the
    // set-up dialog below is exactly what such a user asked not to be shown.
    if (await locator<AiCredentialStorage>().isHidden()) return;
    if (!await _photoAvailable) {
      if (!mounted) return;
      await _openSettings(
        arguments: const SettingsScreenArguments(openAiAssist: true),
      );
      if (!mounted || !await _photoAvailable) return;
    }
    if (!mounted) return;
    await _onPhotoPressed();
  }

  @override
  void dispose() {
    // registerFactory hands out a new instance per navigation, so this
    // screen owns it and has to close it.
    _bloc.close();
    unawaited(_historySubscription?.cancel());
    _textFocus.dispose();
    _textController.dispose();
    for (final controller in _amountControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AbsorbPointer(
      absorbing: _submitting,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          // Once there are rows the screen is a review, whichever way in the
          // user came — typed here, described on the add-food screen, or
          // photographed.
          title: BlocBuilder<BulkAddBloc, BulkAddState>(
            bloc: _bloc,
            buildWhen: (old, next) =>
                old is! BulkAddLoadedState ||
                next is! BulkAddLoadedState ||
                old.rows.length != next.rows.length ||
                old.source != next.source,
            builder: (context, state) => Text(
              state is BulkAddLoadedState && state.rows.isNotEmpty
                  ? S.of(context).bulkAddReviewTitle
                  : S.of(context).bulkAddTitle,
            ),
          ),
          actions: [
            // Only offered when the user has a key enabled. There is no
            // offline way to read a photo, so showing the action to everyone
            // would advertise a button that can only ever apologise.
            FutureBuilder<bool>(
              future: _photoAvailable,
              builder: (context, snapshot) => snapshot.data == true
                  ? Semantics(
                      identifier: 'bulk-add-photo',
                      child: IconButton(
                        onPressed: _onPhotoPressed,
                        icon: const Icon(Icons.photo_camera_rounded),
                        tooltip: S.of(context).bulkAddPhotoLabel,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        body: SafeArea(
          child: BlocBuilder<BulkAddBloc, BulkAddState>(
            bloc: _bloc,
            buildWhen: (old, next) =>
                old is! BulkAddLoadedState ||
                next is! BulkAddLoadedState ||
                old.rows.length != next.rows.length ||
                old.source != next.source,
            builder: (context, state) => LayoutBuilder(
              builder: (context, constraints) => Column(
                children: [
                  // The **field** is bounded, not the block. At 2x on a 320dp
                  // screen the entry block measured 388px — a four-line field
                  // plus a full-height button — against about 595px of body,
                  // and with the submit bar's 192 that left the rows nothing
                  // and overflowed by 14px. #820.
                  //
                  // Capping the whole block was tried first and is worse: the
                  // Search button falls below the fold inside the scroll view,
                  // so the primary action of the screen has to be scrolled to.
                  // Bounding the field alone keeps the button where it is.
                  //
                  // A ceiling rather than fewer `maxLines`: shrinking the field
                  // at large text scales would take multi-line entry away from
                  // exactly the users who need the biggest text, on a screen
                  // that exists for typing several items at once.
                  if (state is BulkAddLoadedState &&
                      state.source == BulkAddReadSource.photo)
                    _buildPhotoSource(context)
                  else
                    _buildInput(
                      context,
                      state,
                      maxFieldHeight: constraints.maxHeight * 0.20,
                    ),
                  Semantics(
                    identifier: 'bulk-meal-type',
                    child: SizedBox(
                      height: 48,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Wrap(
                          spacing: 6,
                          children: [
                            for (final entry in {
                              IntakeTypeEntity.breakfast: '早餐',
                              IntakeTypeEntity.lunch: '午餐',
                              IntakeTypeEntity.dinner: '晚餐',
                              IntakeTypeEntity.snack: '加餐',
                            }.entries)
                              Semantics(
                                identifier: 'bulk-meal-${entry.key.name}',
                                child: ChoiceChip(
                                  label: Text(entry.value),
                                  selected: _selectedMealType == entry.key,
                                  onSelected: (_) => setState(
                                    () => _selectedMealType = entry.key,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (state is BulkAddInitial)
                    SizedBox(
                      height: 44,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final text in [
                              ..._recent,
                              '两个水煮蛋、200ml纯牛奶、一片全麦面包',
                              '午饭吃了一碗米饭、150g水煮鸡胸肉',
                            ])
                              Semantics(
                                identifier: 'bulk-recent-text',
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: ActionChip(
                                    label: Text(text),
                                    onPressed: () {
                                      _textController.text = text;
                                      _textFocus.requestFocus();
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(child: _buildBody(context, state)),
                  if (state is BulkAddLoadedState)
                    BlocBuilder<BulkAddBloc, BulkAddState>(
                      bloc: _bloc,
                      buildWhen: (_, next) => next is BulkAddLoadedState,
                      builder: (context, current) =>
                          current is BulkAddLoadedState
                          ? _buildSubmitBar(context, current)
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Puts the hint above [body] without letting it push anything off screen.
  ///
  /// It lives in the body rather than in the entry block above, which is
  /// fixed: adding a standing line there overflowed the column by 184px at 2x
  /// on a 320dp screen, the same defect #820 fixed and the same one #824
  /// uncovered under it. This region is the one that can give ground.
  Widget _withModelHint(BuildContext context, Widget body) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _buildModelHint(context),
      Expanded(child: body),
    ],
  );

  /// The line that says a model could read this, for a user who has never
  /// configured one.
  ///
  /// It names the API key requirement before the tap. The app ships no model,
  /// so a reader who follows this without knowing that lands in a third-party
  /// signup nothing warned them about — the qualifier is what keeps a
  /// standing offer from being a bait.
  ///
  /// It carries the same Experimental marker every other AI surface carries.
  /// This is the most-seen of them, and marking the quiet surfaces while
  /// leaving the loudest one bare would invert the emphasis.
  ///
  /// It says nothing about where nutrition values come from. A model may
  /// never produce them, and that guarantee is reassurance rather than
  /// something that changes whether this tap leads anywhere — it belongs on
  /// the agreement, which is where it is.
  Widget _buildModelHint(BuildContext context) => FutureBuilder<bool>(
    future: _modelUnknown,
    builder: (context, snapshot) {
      // Nothing until the keystore read lands, and nothing for anyone who has
      // configured a provider. A line that appeared and then vanished would
      // resize the screen under someone already typing.
      if (snapshot.data != true) return const SizedBox.shrink();
      final s = S.of(context);
      final theme = Theme.of(context);
      return Semantics(
        identifier: 'bulk-add-model-hint',
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InkWell(
            // Asks for the AI dialog by name, the same way the failure
            // notices below have since #852. Plain Settings opens with the
            // AI row several category groups down, and of this screen's two
            // audiences the one reading this hint is the one that knows
            // least about where it is going — sending it the longer way
            // round was exactly backwards. #992.
            onTap: () => _openSettings(
              arguments: const SettingsScreenArguments(openAiAssist: true),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s.bulkAddModelHintLabel} · '
                          '${s.aiAssistExperimentalLabel}',
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          s.bulkAddModelHintKeyLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  /// Stands in for the text field once a photo has been read: there is no
  /// typed line to edit, so the one thing to offer is another photo.
  Widget _buildPhotoSource(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: AppCard(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 52,
                height: 52,
                color: theme.colorScheme.secondaryContainer,
                child: _lastPhotoBytes != null
                    ? Image.memory(_lastPhotoBytes!, fit: BoxFit.cover)
                    : Icon(
                        Icons.image_outlined,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AutoSizeText(
                S.of(context).bulkAddYourPhotoLabel,
                maxLines: 1,
                minFontSize: 12,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Semantics(
              identifier: 'bulk-add-photo-retake',
              child: FilledButton.tonalIcon(
                onPressed: _onPhotoPressed,
                icon: const Icon(Icons.photo_camera_rounded, size: 16),
                label: Text(S.of(context).bulkAddRetakeLabel),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInput(
    BuildContext context,
    BulkAddState state, {
    required double maxFieldHeight,
  }) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Scrolls past its ceiling rather than being clipped: what is typed
        // must stay reachable, and at ordinary text sizes four lines are far
        // below this so nothing changes.
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxFieldHeight),
          child: Semantics(
            identifier: 'bulk-add-input',
            child: TextField(
              focusNode: _textFocus,
              controller: _textController,
              minLines: 2,
              maxLines: 4,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _onParseButtonPressed(),
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(
                hintText: S.of(context).bulkAddInputHint,
                // Dictate the meal, then match it straight away.
                suffixIcon: VoiceInputButton(
                  key: _voice,
                  controller: _textController,
                  onDictated: (_) => _onParsePressed(),
                ),
                filled: true,
                fillColor: Theme.of(
                  context,
                ).colorScheme.surface.withValues(alpha: 0.45),
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // With rows on screen the same action re-reads an edited line, and
        // steps back to an outlined button so it does not compete with the
        // save button below.
        Semantics(
          identifier: 'bulk-add-parse',
          child: state is BulkAddLoadedState && state.rows.isNotEmpty
              ? OutlinedButton.icon(
                  onPressed: _onParseButtonPressed,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(S.of(context).bulkAddUpdateMatchesLabel),
                  style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                )
              : FilledButton.icon(
                  onPressed: _onParseButtonPressed,
                  icon: const Icon(Icons.search),
                  label: Text(S.of(context).bulkAddParseLabel),
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                ),
        ),
      ],
    ),
  );

  Widget _buildBody(BuildContext context, BulkAddState state) {
    if (state is BulkAddLoadingState) {
      return FutureBuilder<bool>(
        future: _waitsOnOwnServer,
        builder: (context, snapshot) => _ReadProgress(
          key: ValueKey(state.attempt),
          ownServer: snapshot.data == true,
          cancel: () => _bloc.add(const CancelBulkReadEvent()),
        ),
      );
    }
    if (state is BulkAddErrorState) {
      return _centeredMessage(
        context,
        S.of(context).bulkAddSearchFailedLabel,
        recover: _lastPhoto != null,
      );
    }
    if (state is BulkAddPhotoErrorState) {
      return _centeredMessage(
        context,
        switch (state.error) {
          BulkAddPhotoError.unavailable =>
            S.of(context).bulkAddPhotoUnavailableLabel,
          BulkAddPhotoError.auth => S.of(context).bulkAddPhotoKeyRejectedLabel,
          BulkAddPhotoError.transient => S.of(context).bulkAddPhotoFailedLabel,
          BulkAddPhotoError.camera =>
            S.of(context).bulkAddPhotoCameraFailedLabel,
          BulkAddPhotoError.unreadable =>
            S.of(context).bulkAddPhotoUnreadableLabel,
          BulkAddPhotoError.unsupported =>
            S.of(context).bulkAddPhotoUnsupportedLabel,
          BulkAddPhotoError.insecureDestination =>
            S.of(context).bulkAddModelInsecureServerLabel,
          BulkAddPhotoError.billing => S.of(context).bulkAddPhotoNoCreditLabel,
        },
        // #992. Three of these sentences send the user to Settings by name and
        // the fourth is answered there too, but only the *text* path ever
        // carried a way in — the photo path said "check it in Settings" and
        // left the user to find it, which is the hunt #852 already fixed once,
        // in the same dialog, for the same failures.
        //
        // Exhaustive, and deliberately not a `_ => null` default: a ninth photo
        // failure has to say here whether Settings answers it, rather than
        // inheriting silence from a case nobody weighed it against.
        //
        // The four that get nothing point somewhere else, and a Settings button
        // under them would send the user to fix the one thing that is not
        // broken: the camera case is a permission the OS holds, the unreadable
        // case wants a different photograph, the transient case wants the
        // connection or another attempt, and the billing case is settled on the
        // provider's own site — its sentence says so.
        recover:
            state.error == BulkAddPhotoError.transient ||
            state.error == BulkAddPhotoError.unreadable ||
            state.error == BulkAddPhotoError.camera,
        action: switch (state.error) {
          BulkAddPhotoError.unavailable ||
          BulkAddPhotoError.auth ||
          BulkAddPhotoError.unsupported ||
          BulkAddPhotoError.insecureDestination => () => _openAiSettings(
            context,
          ),
          BulkAddPhotoError.transient ||
          BulkAddPhotoError.camera ||
          BulkAddPhotoError.unreadable ||
          BulkAddPhotoError.billing => null,
        },
      );
    }
    if (state is! BulkAddLoadedState) {
      // Scrollable because here the line *is* the body and takes a tight
      // height from the Expanded above: at 2x in German its two rows want
      // 112px more than this region has before anything has been parsed.
      // Scrolling rather than clipping, for the reason #777 settled — the
      // words are the point.
      return SingleChildScrollView(child: _buildModelHint(context));
    }
    if (state.rows.isEmpty) {
      return _withModelHint(
        context,
        _centeredMessage(context, switch (state) {
          // A bad segment explains itself; that outranks either generic line.
          _ when state.parseErrors.isNotEmpty => _parseErrorsText(
            context,
            state.parseErrors,
          ),
          // The model looked at a photograph and reported no food. "Nothing to
          // log yet" is true but reads as though nothing happened, and the
          // notice that would have said a photo was read is not drawn on this
          // branch — so the one screen where the user most needs to know a
          // machine answered was the one screen that never said so.
          _ when state.source == BulkAddReadSource.photo =>
            S.of(context).bulkAddPhotoNoFoodLabel,
          _ => S.of(context).bulkAddNothingToLogLabel,
        }, recover: state.source == BulkAddReadSource.photo),
      );
    }

    // The list is the labelled surface, not each child — row identifiers
    // would churn every time the row count changes.
    final list = Semantics(
      identifier: 'bulk-add-row-list',
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: state.rows.length + (state.parseErrors.isEmpty ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          if (index == state.rows.length) {
            return _buildParseErrors(context, state.parseErrors);
          }
          return BlocBuilder<BulkAddBloc, BulkAddState>(
            bloc: _bloc,
            buildWhen: (old, next) =>
                next is BulkAddLoadedState &&
                index < next.rows.length &&
                (old is! BulkAddLoadedState ||
                    index >= old.rows.length ||
                    !identical(old.rows[index], next.rows[index])),
            builder: (context, current) =>
                current is BulkAddLoadedState && index < current.rows.length
                ? _buildRow(context, current, index)
                : const SizedBox.shrink(),
          );
        },
      ),
    );

    // A model failure that will still be true tomorrow gets said out loud,
    // even though the rows below are perfectly usable parser output. The
    // alternative is what a Pixel 6 actually did with a mistyped key: a
    // plausible screen, a silent 401 on every request, and nothing anywhere
    // to suggest the feature was not running.
    final failure = state.modelFailure;
    if (failure != null) {
      return _noticeAbove(
        context,
        list,
        // The icon tracks the text. A key-off glyph beside "you are out of
        // credit" contradicts the sentence next to it, and the whole point
        // of telling these failures apart is not to send someone to fix the
        // one thing that is not broken.
        icon: switch (failure) {
          MealTextModelFailure.auth => Icons.key_off_rounded,
          MealTextModelFailure.unsupported => Icons.block_rounded,
          MealTextModelFailure.billing => Icons.credit_card_off_rounded,
          // Not a network glyph, for the same reason the sentence is not
          // about a network: the connection was fine and the clock ran out.
          MealTextModelFailure.timeout => Icons.timer_off_rounded,
          // A lock, not a broken plug. Nothing failed to connect — the app
          // declined to send in the clear.
          MealTextModelFailure.insecureDestination => Icons.lock_outline,
        },
        text: switch (failure) {
          MealTextModelFailure.auth =>
            S.of(context).bulkAddModelKeyRejectedLabel,
          MealTextModelFailure.unsupported =>
            S.of(context).bulkAddModelUnsupportedLabel,
          MealTextModelFailure.billing =>
            S.of(context).bulkAddModelNoCreditLabel,
          MealTextModelFailure.timeout =>
            S.of(context).bulkAddModelTimedOutLabel,
          MealTextModelFailure.insecureDestination =>
            S.of(context).bulkAddModelInsecureServerLabel,
        },
        // Coloured as a warning, unlike the neutral "read by AI" banner:
        // this one is asking the user to go and change something.
        emphasised: true,
        // #777: the advice used to be the tail of the sentence, and the tail
        // is what a three-line cap ate. It is a control now, so it cannot be
        // truncated at any text scale — and every one of these failures is
        // answered in the same place.
        //
        // #852: which is why it asks for that place by name. Plain Settings
        // opens on Units & Energy and the AI row is four category groups
        // below it, so the recovery from "your server did not answer in
        // time" used to end in a hunt through a long list. The failure kind
        // does not appear here on purpose: the auth, unsupported, billing,
        // timeout and insecure-destination cases are all fixed in this one
        // dialog, so they all ask for the same thing.
        action: () => _openAiSettings(context),
      );
    }

    if (state.source == BulkAddReadSource.parser) return list;

    // Shown above the rows, not inside one. A model read the whole input, so
    // the caution belongs to the batch — and the confirmation step is only
    // meaningful if the user knows what did the reading.
    //
    // The photo wording is stronger on purpose. Reading typed text, the user
    // can compare a row against what they wrote; reading a photograph there
    // is nothing to compare against, and the food itself may be misidentified
    // rather than merely mis-measured.
    final photo = state.source == BulkAddReadSource.photo;
    return _noticeAbove(
      context,
      list,
      icon: photo ? Icons.photo_camera_rounded : Icons.auto_awesome_rounded,
      text: photo
          ? S.of(context).bulkAddReadFromPhotoLabel
          : S.of(context).bulkAddReadByModelLabel,
    );
  }

  /// A one-line banner above the rows. The caution belongs to the batch, not
  /// to any single row, so it sits above the list rather than inside it.
  Widget _noticeAbove(
    BuildContext context,
    Widget list, {
    required IconData icon,
    required String text,
    bool emphasised = false,
    VoidCallback? action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // The ceiling is a share of what this widget was actually given, not of
    // the screen: the screen includes the app bar and the input above, so a
    // fraction of it overflows the part that is left.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Semantics(
            identifier: 'bulk-add-model-notice',
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: emphasised
                  ? scheme.errorContainer
                  : scheme.surfaceContainerHighest,
              // **Bounded, and scrollable rather than clipped.** Dropping the
              // cap on its own overflowed by 317px at 2x on a 320dp screen —
              // the notice sits above the rows in a `Column`, so its height
              // comes straight out of them. A ceiling gives the rows their
              // share back; scrolling is what stops the ceiling becoming a
              // second truncation, which is the bug this is fixing.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.4,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            icon,
                            size: 16,
                            color: emphasised
                                ? scheme.onErrorContainer
                                : scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              text,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: emphasised
                                        ? scheme.onErrorContainer
                                        : null,
                                  ),
                              // **No cap.** There used to be three lines, on the
                              // reasoning that these run long in German. Measured for
                              // #777, every one of them overran it — in English too —
                              // and no cap survives the combination that matters:
                              // German at 2x on a 320dp screen needed twenty lines,
                              // which is when the words are needed most. Now that the
                              // advice is a button, what is left is one sentence: two
                              // or three lines on a handset, up to eight at 2x on the
                              // narrowest screen, and never cut off.
                            ),
                          ),
                        ],
                      ),
                      // **Below the sentence, not beside it.** Sharing the row was
                      // measured first and is worse: a button takes about 120px,
                      // which on a 320dp screen leaves the text 144 and pushes
                      // German at 2x back up to twelve lines. Full width for the
                      // words, the control underneath.
                      if (action != null)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Semantics(
                            identifier: 'bulk-add-notice-action',
                            child: TextButton(
                              onPressed: action,
                              style: TextButton.styleFrom(
                                foregroundColor: emphasised
                                    ? scheme.onErrorContainer
                                    : null,
                                visualDensity: VisualDensity.compact,
                              ),
                              child: Text(S.of(context).settingsLabel),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: list),
        ],
      ),
    );
  }

  /// The one place every "change a setting" recovery on this screen goes.
  ///
  /// Shared rather than repeated so the two paths cannot drift: the photo
  /// failures are answered in the same dialog as the text ones, and the whole
  /// point of #852 is that the route carries *which* part of Settings to
  /// open. A second copy of these arguments is a second chance to lose them.
  /// Every route from this screen to the AI dialog, so all of them both
  /// deep-link (#852, #992) and re-resolve on the way back (#992).
  ///
  /// Delegating rather than pushing directly is the whole point: this had
  /// three call sites — the discovery hint, the text failure notice and the
  /// photo failure action — and only the ones that went through
  /// [_openSettings] noticed a provider configured while they were away.
  void _openAiSettings(BuildContext context) => unawaited(
    _openSettings(arguments: const SettingsScreenArguments(openAiAssist: true)),
  );

  /// A message that fills the body, optionally with something to do about it.
  ///
  /// [action] is optional because most callers have nothing to offer: a
  /// failed food search and an empty parse are not fixed anywhere in
  /// particular, so they stay a sentence and nothing else.
  Widget _centeredMessage(
    BuildContext context,
    String message, {
    VoidCallback? action,
    bool recover = false,
  }) => Padding(
    padding: const EdgeInsets.all(24),
    // Scrollable rather than clipped, for the reason #777 settled: this
    // region takes a tight height from the `Expanded` above, and German at 2x
    // on a 320dp screen wants 484px more than it has. A bare `Column` there
    // paints its overflow past the bottom of the screen, and the button is
    // the last thing in it — so the control this change exists to add would
    // have been the first thing to go: in the tree, and untappable. Measured,
    // not assumed; the test pins it.
    child: Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            if (recover)
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  if (_lastPhoto != null)
                    Semantics(
                      identifier: 'bulk-retry-photo',
                      child: TextButton(
                        onPressed: () {
                          _resetAmountControllers();
                          _bloc.add(
                            ReadMealPhotoEvent(
                              photo: _lastPhoto!,
                              localeCode: Localizations.localeOf(
                                context,
                              ).languageCode,
                              usesImperialUnits: _args.usesImperialUnits,
                            ),
                          );
                        },
                        child: const Text('原图重试'),
                      ),
                    ),
                  Semantics(
                    identifier: 'bulk-repick-photo',
                    child: TextButton(
                      onPressed: _onPhotoPressed,
                      child: const Text('重选照片'),
                    ),
                  ),
                  Semantics(
                    identifier: 'bulk-text-recovery',
                    child: TextButton(
                      onPressed: () {
                        _bloc.add(const SwitchToTextEvent());
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _textFocus.requestFocus();
                        });
                      },
                      child: const Text('改用文字记'),
                    ),
                  ),
                  Semantics(
                    identifier: 'bulk-manual-recovery',
                    child: TextButton(
                      onPressed: _showQuickAdd,
                      child: const Text('手动录入'),
                    ),
                  ),
                ],
              ),
            if (action != null)
              Semantics(
                identifier: 'bulk-add-message-action',
                child: TextButton(
                  onPressed: action,
                  child: Text(S.of(context).settingsLabel),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  /// The parser reports *what* was wrong with *which* item; the sentence is
  /// built here, where there is a `BuildContext` to localize it with. See
  /// #631 — these read in English on every locale until they moved.
  String _parseErrorText(BuildContext context, MealTextParseError error) =>
      switch (error) {
        InvalidFoodNameError() =>
          S.of(context).bulkAddErrorInvalidName(error.itemNumber),
        QuantityTooSmallError() =>
          S.of(context).bulkAddErrorQuantityTooSmall(error.itemNumber),
        // `bound` is non-null here by construction, so there is nothing to
        // fall back to and no chance of telling the user their quantity has
        // to be "0 or less".
        QuantityTooLargeError(:final bound) =>
          S.of(context).bulkAddErrorQuantityTooLarge(error.itemNumber, bound),
      };

  String _parseErrorsText(
    BuildContext context,
    List<MealTextParseError> errors,
  ) => errors.map((e) => _parseErrorText(context, e)).join('\n');

  Widget _buildParseErrors(
    BuildContext context,
    List<MealTextParseError> errors,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Text(
      _parseErrorsText(context, errors),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.error,
      ),
    ),
  );

  Widget _buildRow(BuildContext context, BulkAddLoadedState state, int index) {
    final row = state.rows[index];
    final theme = Theme.of(context);
    final meal = row.meal;

    final title = _rowTitle(row);
    final faded = row.skipped || !row.isResolved;

    // Both rows below decide between one line and two, so they need the width
    // they were actually given rather than the screen's.
    return Opacity(
      opacity: row.skipped ? 0.55 : 1.0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: AppCard(
          borderRadius: 18,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final available = constraints.maxWidth;
              final actions = _rowActions(context, index, row);
              // A `TextButton` is its label plus Material's padding, floored at
              // its minimum size. At 2x on a 320dp screen the German "skip"
              // alone measures 353px of the 288 this row gets, and a `Row`
              // answers that by squeezing the name to nothing and overflowing
              // by 65 anyway. #824.
              final actionsWidth = actions.fold<double>(
                0,
                (sum, action) => sum + _actionWidth(context, action.label),
              );
              // Below this the name has no share of the line worth reading, so
              // the controls take a line of their own and leave it the width.
              final stacked =
                  available - actionsWidth <
                  MediaQuery.textScalerOf(context).scale(72);

              final buttons = [
                for (final action in actions)
                  TextButton(
                    onPressed: action.onPressed,
                    child: Text(action.label),
                  ),
              ];

              final titleBlock = InkWell(
                onTap: row.isResolved
                    ? () => _showCandidatePicker(index, row)
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // User content inside a Row: shrink to fit before
                    // ellipsizing, never wrap (AGENTS.md).
                    AutoSizeText(
                      title,
                      maxLines: 1,
                      minFontSize: 12,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        decoration: row.skipped
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    // The brand names *which* food this is; a warning only
                    // qualifies it. They were alternatives, and that inverted
                    // the intent below: the more doubtful a row looked, the
                    // less identifying detail it showed. #847 found the cost
                    // on a Pixel 6 — "Spiegeleier" resolved to Haribo's gummy
                    // sweets, and because the row also carried a unit warning,
                    // the word "Haribo" never reached the screen. The one
                    // field that gives the mistake away is the one a warning
                    // used to hide, so it is now unconditional.
                    if (meal?.brands != null)
                      Text(
                        meal!.brands!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (!row.isResolved)
                      Text(
                        S.of(context).bulkAddNoMatchLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      )
                    else if (row.isLowConfidence)
                      Text(
                        S.of(context).bulkAddUncertainLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.tertiary,
                        ),
                      )
                    // A bare count the app could not interpret. Shown
                    // below a doubtful match, because a wrong food
                    // matters more than a wrong unit on the right one.
                    else if (row.amountNeedsCheck)
                      Text(
                        S.of(context).bulkAddCheckAmountLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.tertiary,
                        ),
                      )
                    // Last, and the quietest of the four. The others say
                    // something is probably wrong; this only says the number
                    // is the app's rather than the user's, so it takes the
                    // muted surface colour instead of an accent. #864.
                    else if (row.amountIsProvisional)
                      Text(
                        S.of(context).bulkAddDefaultAmountLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (stacked)
                    // Stretched, so each label is bounded by the line rather
                    // than by whatever is left of it.
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [titleBlock, ...buttons],
                    )
                  else
                    // Unchanged wherever they fit, which is every ordinary
                    // text size: name on the left, controls on the right.
                    Row(
                      children: [
                        Expanded(child: titleBlock),
                        ...buttons,
                      ],
                    ),
                  if (!faded && row.amountWouldBeWrong) ...[
                    Text(
                      '待确认：请核对数量并重新选择单位后再保存。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                    if (row.replacementNeedsCheck)
                      Wrap(
                        children: [
                          if (row.previousTotal != null && meal != null)
                            TextButton(
                              onPressed: () => _bloc.add(
                                ChangeRowUnitEvent(
                                  index,
                                  meal.isLiquid ? 'ml' : 'g',
                                  keepTotal: true,
                                ),
                              ),
                              child: Text(
                                '保留总量 ${_oneDecimal(row.previousTotal!)} ${meal.isLiquid ? "ml" : "g"}',
                              ),
                            ),
                          if (isPortionUnit(row.unit) && !row.invalidServing)
                            TextButton(
                              onPressed: () => _bloc.add(
                                ChangeRowUnitEvent(index, row.unit),
                              ),
                              child: const Text('保留份数'),
                            ),
                        ],
                      ),
                  ],
                  if (meal != null)
                    Builder(
                      builder: (_) {
                        final visual = FoodVisualLookup.resolveForIntakeSync(
                          code: meal.code,
                          name: meal.name,
                        );
                        return FoodCoverAvatar(
                          category: visual.meta?.category ?? '自定义',
                          isSupplement: visual.meta?.isSupplement ?? false,
                          absPhotoPath: visual.absPhotoPath,
                          size: 40,
                        );
                      },
                    ),
                  if (row.meal?.brands?.startsWith('AI 估算') == true)
                    Text(row.meal!.brands!, style: theme.textTheme.bodySmall),
                  _addonControls(row),
                  Semantics(
                    identifier: 'bulk-ai-estimate',
                    child: TextButton(
                      onPressed: _estimating.contains(row.resolved.parsed)
                          ? null
                          : () => _estimateRow(index, row),
                      child: Text(
                        _estimating.contains(row.resolved.parsed)
                            ? '正在估算…'
                            : 'AI 估算热量',
                      ),
                    ),
                  ),
                  if (!faded)
                    _buildAmountRow(context, state, index, row, available),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// What the row is called, on screen and in any message about it: the
  /// matched food, or the words the user typed when nothing matched.
  String _rowTitle(BulkAddRow row) =>
      row.meal?.name ?? row.resolved.parsed.query;

  /// The controls on a row, as label and action rather than as widgets, so
  /// that what is measured cannot drift from what is drawn.
  List<({String label, VoidCallback onPressed})> _rowActions(
    BuildContext context,
    int index,
    BulkAddRow row,
  ) => [
    if (!row.isResolved)
      (label: S.of(context).quickAddCardLabel, onPressed: _showQuickAdd),
    (
      label: row.skipped
          ? S.of(context).bulkAddIncludeLabel
          : S.of(context).bulkAddSkipLabel,
      onPressed: () => _bloc.add(ToggleRowSkippedEvent(index)),
    ),
  ];

  /// The width a text button needs for [label]: the label itself, Material's
  /// horizontal padding at its widest, and never less than the narrowest a
  /// button is allowed to be.
  double _actionWidth(BuildContext context, String label) => math.max(
    _minButtonWidth,
    _textWidth(context, label, Theme.of(context).textTheme.labelLarge) +
        _buttonPadding,
  );

  static const _buttonPadding = 24.0;
  static const _minButtonWidth = 64.0;

  /// The width [text] needs at the current text scale.
  ///
  /// Measured rather than estimated. These rows have to choose between one
  /// line and two, and an estimate wide enough to be safe for the widest
  /// possible glyphs is about twice too wide for a real font — it would
  /// stack the controls on screens where they comfortably fit.
  double _textWidth(BuildContext context, String text, TextStyle? style) =>
      (TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout()).width;

  Widget _buildAmountRow(
    BuildContext context,
    BulkAddLoadedState state,
    int index,
    BulkAddRow row,
    double available,
  ) {
    final controller = _amountControllers.putIfAbsent(
      index,
      () => TextEditingController(text: row.amountText),
    );
    if (controller.text != row.amountText) {
      controller.text = row.amountText;
    }

    final theme = Theme.of(context);
    // The quantity box was a flat 110px while every label beside it grew with
    // the text scale, so at 2x on a 320dp screen this row wanted 532px of a
    // 288px slot and overflowed by 244. It scales now, like the other fixed
    // widths in the app. #824.
    final fieldWidth = MediaQuery.textScalerOf(context).scale(84);
    final unitWidth = _unitDropdownWidth(context, row) + _unitPillPadding;
    final energyText = row.amountWouldBeWrong
        ? '—'
        : _energyLabel(context, row);
    final detailText = _energyDetailLabel(context, row);
    final energyWidth = math.max(
      _textWidth(context, energyText, theme.textTheme.titleSmall),
      _textWidth(context, detailText, theme.textTheme.bodySmall),
    );
    final stacked =
        available < fieldWidth + 8 + unitWidth + 8 + math.min(energyWidth, 110);

    final field = TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(bulkAddQuantityPattern),
      ],
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        hintText: S.of(context).quantityLabel,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        filled: true,
        fillColor: theme.colorScheme.surface.withValues(alpha: 0.45),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          borderSide: BorderSide.none,
        ),
      ),
      onChanged: (value) {
        if (_quantityErrors.containsKey(index)) {
          setState(() => _quantityErrors.remove(index));
        }
        _bloc.add(ChangeRowAmountEvent(index, value));
      },
    );

    final unit = Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: row.effectiveUnit,
          items: _unitItems(context, row),
          isDense: true,
          borderRadius: BorderRadius.circular(14),
          isExpanded: false,
          onChanged: (value) {
            if (value != null) _bloc.add(ChangeRowUnitEvent(index, value));
          },
        ),
      ),
    );

    final energy = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          energyText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        if (detailText.isNotEmpty)
          Text(
            detailText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 11.5,
            ),
          ),
      ],
    );

    final error = _quantityErrors[index];

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stacked)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(width: fieldWidth, child: field),
                    unit,
                  ],
                ),
                const SizedBox(height: 6),
                Align(alignment: AlignmentDirectional.centerEnd, child: energy),
              ],
            )
          else
            Row(
              children: [
                SizedBox(width: fieldWidth, child: field),
                const SizedBox(width: 8),
                unit,
                const SizedBox(width: 8),
                Expanded(child: energy),
              ],
            ),
          // The whole width, not the field's. `errorText` would put this
          // inside a 110px box, where every one of the three sentences
          // ellipsizes to nothing worth reading — and the decimal rule, the
          // one constraint stated nowhere else in the UI, is the longest of
          // them.
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _quantityErrorText(context, error),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Says which of the three failures this is. They used to render
  /// identically, as the field's own name.
  String _quantityErrorText(
    BuildContext context,
    BulkAddQuantityError error,
  ) => switch (error) {
    BulkAddQuantityError.malformed => S.of(context).bulkAddRowQuantityInvalid,
    BulkAddQuantityError.tooSmall => S.of(context).bulkAddRowQuantityTooSmall,
    BulkAddQuantityError.tooLarge =>
      S.of(context).bulkAddRowQuantityTooLarge(bulkAddMaxQuantity),
  };

  /// What the unit dropdown needs to show its longest unit without clipping
  /// it: the dropdown sizes itself to its widest item, plus its arrow.
  double _unitDropdownWidth(BuildContext context, BulkAddRow row) {
    final style = Theme.of(context).textTheme.titleMedium;
    var widest = 0.0;
    for (final unit in row.allowedUnits) {
      widest = math.max(
        widest,
        _textWidth(context, _unitLabel(context, unit, row), style),
      );
    }
    return widest + _dropdownArrowWidth;
  }

  static const _dropdownArrowWidth = 24.0;
  static const _unitPillPadding = 24.0;

  /// Empty when the amount is not yet usable or the food has no energy value.
  String _energyLabel(BuildContext context, BulkAddRow row) {
    final meal = row.meal;
    if (meal == null) return '';
    final quantity = double.tryParse(row.amountText.replaceAll(',', '.'));
    if (quantity == null || quantity <= 0) return '';
    final composed = _compose(row);
    final kcal =
        composed.amount * (composed.meal.nutriments.energyPerUnit ?? 0);
    return EnergyDisplay.formatWithUnit(context, kcal);
  }

  /// The line under the energy figure, or empty when there is nothing to
  /// say yet.
  String _energyDetailLabel(BuildContext context, BulkAddRow row) {
    final meal = row.meal;
    if (meal == null) return '';
    final quantity = double.tryParse(row.amountText.replaceAll(',', '.'));
    if (quantity == null || quantity <= 0) return '';
    if (row.amountWouldBeWrong) return "";
    final unit = row.effectiveUnit;
    final base = convertQuantityToBaseUnit(quantity, unit, meal);
    final s = S.of(context);
    if (!_addonFoods.containsKey(meal.code) &&
        (isPortionUnit(unit) ||
            unit == "oz" ||
            unit == "fl oz" ||
            unit == "fl.oz")) {
      final baseUnit = meal.isLiquid ? s.milliliterUnit : s.gramUnit;
      return '≈ ${base.round()} $baseUnit';
    }
    final composed = _compose(row);
    final n = composed.meal.nutriments;
    String part(String label, double? per100) => per100 == null
        ? ''
        : '${label.toUpperCase()} ${_oneDecimal(per100 * composed.amount / 100)}';
    return [
      part(s.proteinLabelShort, n.proteins100),
      part(s.carbsLabelShort, n.carbohydrates100),
      part(s.fatLabelShort, n.fat100),
    ].where((p) => p.isNotEmpty).join(' · ');
  }

  static String _oneDecimal(double value) {
    final rounded = (value * 10).round() / 10;
    return rounded == rounded.roundToDouble()
        ? rounded.toStringAsFixed(0)
        : rounded.toStringAsFixed(1);
  }

  List<DropdownMenuItem<String>> _unitItems(
    BuildContext context,
    BulkAddRow row,
  ) => [
    for (final unit in row.allowedUnits)
      DropdownMenuItem(
        value: unit,
        child: Text(
          _unitLabel(context, unit, row),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
  ];

  /// Takes the row because one of the six units is not a fixed word: the
  /// food names its own portion, and "3 slice" says what "3 serving" only
  /// implies. Display only — the value behind it stays `serving` (#864).
  String _unitLabel(BuildContext context, String unit, BulkAddRow row) {
    // A named portion shows its own word — "slice", "cup" — which is the
    // whole point of offering more than one. Only when the text is in the
    // reader's language: the backend says per portion whether it is, and
    // showing English to the other eight locales is what #966 gated.
    final portions = row.meal?.portions ?? const [];
    if (isPortionUnit(unit) && portions.isNotEmpty) {
      final index = effectivePortionIndex(unit);
      if (index < portions.length) {
        final portion = portions[index];
        final label = householdPortionLabel(
          portion.label,
          languageCode: Localizations.localeOf(context).languageCode,
          textIsLocalized: portion.localized,
        );
        if (label != null) return label;
      }
    }
    return _fixedUnitLabel(context, unit, row);
  }

  String _fixedUnitLabel(BuildContext context, String unit, BulkAddRow row) =>
      switch (UnitDropdownItem.g.fromString(storedUnit(unit))) {
        UnitDropdownItem.g => S.of(context).gramUnit,
        UnitDropdownItem.ml => S.of(context).milliliterUnit,
        UnitDropdownItem.gml => S.of(context).gramMilliliterUnit,
        UnitDropdownItem.oz => S.of(context).ozUnit,
        UnitDropdownItem.flOz => S.of(context).flOzUnit,
        UnitDropdownItem.serving =>
          householdPortionLabel(
                row.meal?.servingSize,
                languageCode: Localizations.localeOf(context).languageCode,
                textIsLocalized: row.meal?.servingSizeIsLocalized ?? false,
              ) ??
              S.of(context).servingLabel,
      };

  Widget _buildSubmitBar(BuildContext context, BulkAddLoadedState state) {
    final count = state.loggableCount;
    final reviewPending = _pendingId != null && !state.fullyReviewed;
    // The total of what the button will log, so the batch can be judged
    // before it reaches the diary rather than after. Kept per row so the
    // total is the sum of the rows as shown (#1469).
    final rowKcals = <double>[];
    for (final row in state.loggableRows) {
      final quantity = double.tryParse(row.amountText.replaceAll(',', '.'));
      if (quantity == null || quantity <= 0) continue;
      rowKcals.add(
        _compose(row).amount *
            (_compose(row).meal.nutriments.energyPerUnit ?? 0),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          identifier: 'bulk-add-submit',
          child: FilledButton(
            onPressed: count == 0 || _submitting || reviewPending
                ? null
                : () => _onSubmitPressed(state),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
              padding: const EdgeInsets.symmetric(horizontal: 22),
              shape: const StadiumBorder(),
            ),
            // One line where label and total fit side by side, which is every
            // ordinary text size; otherwise the total moves under the label
            // instead of squeezing it — the label is the action.
            child: LayoutBuilder(
              builder: (context, constraints) {
                final label = reviewPending
                    ? '请先核对或跳过待确认项'
                    : _args.logTray == null
                    ? S.of(context).bulkAddSubmitLabel(count)
                    : S.of(context).bulkAddToListLabel(count);
                final kcal = count > 0
                    ? EnergyDisplay.formatSumWithUnit(context, rowKcals)
                    : null;
                final style = Theme.of(context).textTheme.labelLarge;
                final iconWidth = MediaQuery.textScalerOf(context).scale(32);
                final fits =
                    kcal == null ||
                    iconWidth +
                            _textWidth(context, label, style) +
                            12 +
                            _textWidth(context, kcal, style) <=
                        constraints.maxWidth;
                final labelRow = Row(
                  mainAxisSize: fits ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_rounded),
                    const SizedBox(width: 8),
                    if (fits) Text(label) else Flexible(child: Text(label)),
                    if (fits && kcal != null) ...[const Spacer(), Text(kcal)],
                  ],
                );
                if (fits) return labelRow;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [labelRow, Text(kcal)],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Find foods or Update matches pressed by hand. Dictation in progress
  /// ends first, or its pause timeout would match the text again and reset
  /// the rows the user may already be correcting.
  void _onParseButtonPressed() {
    _voice.currentState?.cancel();
    _onParsePressed();
  }

  void _onParsePressed() {
    final hint = extractMealTypeHint(_textController.text);
    if (hint.type != null) {
      setState(() => _selectedMealType = hint.type);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已根据描述切换餐次')));
    }
    _textController.text = hint.text;
    _pendingId = null;
    _lastPhoto = null;
    FocusScope.of(context).unfocus();
    _resetAmountControllers();
    _bloc.add(
      ParseBulkTextEvent(
        text: _textController.text,
        usesImperialUnits: _args.usesImperialUnits,
        localeCode: Localizations.localeOf(context).languageCode,
      ),
    );
  }

  Future<void> _onPhotoPressed() async {
    FocusScope.of(context).unfocus();
    final destination = await _photoDestination;
    if (!mounted) return;
    // Refusing rather than guessing: with no identifiable destination there
    // is no honest sentence to put in the sheet, and the sheet is the last
    // moment the user can decline.
    if (destination == null) return;
    final disclosure = switch (destination.provider) {
      AiProvider.deepseek => '此餐食照片将直接发送至 DeepSeek API 解析食物与热量，本应用不会留存副本。',
      AiProvider.anthropic => S.of(context).bulkAddPhotoDisclosureAnthropic,
      AiProvider.openrouter =>
        S.of(context).bulkAddPhotoDisclosureOpenRouter(destination.name),
      // No placeholder: a direct path has no serving vendor to name, so this
      // string is flat where OpenRouter's is parameterised.
      AiProvider.openai => S.of(context).bulkAddPhotoDisclosureOpenAI,
      // The address, and nothing beyond it. Not "no third party receives it",
      // however tempting: the app cannot tell a local runtime from a
      // self-hosted proxy forwarding to OpenAI, and #732 ruled those out of
      // scope by making no claim about them rather than by detecting them.
      // The no-copy sentence below is about this app and still holds.
      AiProvider.ownServer =>
        S.of(context).bulkAddPhotoDisclosureOwnServer(destination.name),
    };
    final pickedSource = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            // The disclosure sits here rather than in a dialog the user has
            // to dismiss: this is the moment a photograph would leave the
            // device, and it is the last moment they can decline.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                '$disclosure '
                '${S.of(sheetContext).bulkAddPhotoDisclosureCommon}\n\n'
                // The photo path has no deterministic fallback, so this is
                // the only surface besides Settings where a user opts into a
                // model. The stability note belongs on both.
                '${S.of(sheetContext).aiAssistExperimentalNote}',
                style: Theme.of(sheetContext).textTheme.bodySmall,
              ),
            ),
            Semantics(
              identifier: 'bulk-add-photo-camera',
              child: ListTile(
                leading: const Icon(Icons.photo_camera_rounded),
                title: Text(S.of(sheetContext).mealImageTakePhoto),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
              ),
            ),
            Semantics(
              identifier: 'bulk-add-photo-gallery',
              child: ListTile(
                leading: const Icon(Icons.photo_library_rounded),
                title: const Text('从相册选择照片'),
                onTap: () =>
                    Navigator.of(sheetContext).pop(ImageSource.gallery),
              ),
            ),
          ],
        ),
      ),
    );
    if (pickedSource == null || !mounted) return;

    final XFile? picked;
    try {
      picked = await ImagePicker().pickImage(source: pickedSource);
    } catch (e, stackTrace) {
      _log.warning('Opening the meal photo camera failed', e, stackTrace);
      if (!mounted) return;
      _bloc.add(const ReadMealPhotoFailedEvent(BulkAddPhotoError.camera));
      return;
    }
    // A cancelled picker is not a failure and says nothing to the user.
    if (picked == null || !mounted || _submitting) return;

    final MealPhoto? photo;
    try {
      // Discards the picker's cache copy once it has been encoded — see
      // [MealPhotoEncoder.encodeAndDiscardSource]. Without it the app leaves
      // the photo on disk, which the settings disclosure says it does not.
      photo = await MealPhotoEncoder.encodeAndDiscardSource(
        picked.path,
        // Per destination, not per app: a server the user runs may be
        // llama.cpp, which cannot decode WebP at all (#747).
        format: MealPhotoFormat.forProvider(destination.provider),
      );
    } catch (e, stackTrace) {
      // Never logged with the path: on Android the picker's temp filename
      // can carry the original image name.
      _log.warning('Encoding a meal photo failed', e, stackTrace);
      if (!mounted) return;
      _bloc.add(const ReadMealPhotoFailedEvent(BulkAddPhotoError.unreadable));
      return;
    }
    if (!mounted) return;

    if (photo == null) {
      _bloc.add(const ReadMealPhotoFailedEvent(BulkAddPhotoError.unreadable));
      return;
    }

    if (_submitting) return;
    _pendingId = null;
    setState(() => _lastPhoto = photo);
    _resetAmountControllers();

    _bloc.add(
      ReadMealPhotoEvent(
        photo: photo,
        usesImperialUnits: _args.usesImperialUnits,
        localeCode: Localizations.localeOf(context).languageCode,
      ),
    );
  }

  void _resetAmountControllers() {
    for (final controller in _amountControllers.values) {
      controller.dispose();
    }
    _amountControllers.clear();
    // Both are keyed by row index, so both belong to the batch that is
    // being replaced. A mark left behind would land on whichever row
    // happens to take that index next.
    _quantityErrors.clear();
  }

  Future<void> _showCandidatePicker(int index, BulkAddRow row) async {
    final chosen = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        // Label the surface, not each row — identifiers would churn with
        // the candidate count.
        child: Semantics(
          identifier: 'bulk-add-candidate-list',
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  S.of(context).bulkAddChooseFoodLabel,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ListTile(
                title: const Text('AI 估算热量'),
                onTap: () {
                  Navigator.of(context).pop();
                  unawaited(_estimateRow(index, row));
                },
              ),
              for (var i = 0; i < row.resolved.candidates.length; i++)
                ListTile(
                  title: Text(row.resolved.candidates[i].name ?? ''),
                  subtitle: Text(
                    _candidateInfo(context, row.resolved.candidates[i]),
                  ),
                  trailing: i == row.selectedIndex
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop(i),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null) _bloc.add(ChangeRowCandidateEvent(index, chosen));
  }

  String _candidateInfo(BuildContext context, MealEntity meal) {
    final base = meal.isLiquid ? 'ml' : 'g';
    final kcal = kcalForQuantity(100, base, meal);
    final source = switch (meal.source) {
      MealSourceEntity.fdc => '标准库',
      MealSourceEntity.off => 'Open Food Facts',
      MealSourceEntity.recipe => '食谱',
      MealSourceEntity.custom => '自定义',
      MealSourceEntity.unknown => '其他',
    };
    return [
      source,
      if (meal.brands?.isNotEmpty == true) meal.brands!,
      if (kcal != null)
        '${EnergyDisplay.formatWithUnit(context, kcal)}/100 $base',
      if (meal.servingQuantity != null)
        '每份 ${_oneDecimal(meal.servingQuantity!)} $base',
    ].join(' · ');
  }

  ({MealEntity meal, double amount}) _compose(BulkAddRow row) {
    final amount = double.tryParse(row.amountText.replaceAll(',', '.')) ?? 0;
    final grams = convertQuantityToBaseUnit(
      amount,
      row.effectiveUnit,
      row.meal!,
    );
    final item = _addonFoods[row.meal!.code];
    if (item == null || item.addons.isEmpty) {
      return (meal: row.meal!, amount: grams);
    }
    final selected = _selection(row, item);
    return composeMealWithAddon(
      item: item,
      baseGrams: grams,
      addon: selected.addon,
      addonMultiplier: selected.multiplier,
    );
  }

  ({String code, FoodAddonOption? addon, double multiplier}) _selection(
    BulkAddRow row,
    FoodLibraryItem item,
  ) {
    final old = _addonSelections[row.resolved.parsed];
    if (old != null && old.code == item.id) return old;
    final picked = selectMealAddon(
      '${row.resolved.parsed.query} ${_textController.text}',
      item.addons,
    );
    return _addonSelections[row.resolved.parsed] = (
      code: item.id,
      addon: picked.addon,
      multiplier: picked.multiplier,
    );
  }

  Widget _addonControls(BulkAddRow row) {
    final item = _addonFoods[row.meal?.code];
    if (item == null || item.addons.isEmpty) return const SizedBox.shrink();
    final selected = _selection(row, item);
    return Wrap(
      spacing: 4,
      children: [
        for (final addon in item.addons)
          ChoiceChip(
            label: Text(addon.name),
            selected: selected.addon?.id == addon.id,
            onSelected: (_) => setState(
              () => _addonSelections[row.resolved.parsed] = (
                code: item.id,
                addon: addon,
                multiplier: selected.multiplier == 0 ? 1 : selected.multiplier,
              ),
            ),
          ),
        for (final entry in {
          0.0: '不加料',
          0.5: '半包 0.5x',
          1.0: '整包 1x',
          2.0: '2包',
        }.entries)
          ChoiceChip(
            label: Text(entry.value),
            selected: selected.multiplier == entry.key,
            onSelected: (_) => setState(
              () => _addonSelections[row.resolved.parsed] = (
                code: item.id,
                addon: entry.key == 0
                    ? null
                    : selected.addon ?? item.addons.first,
                multiplier: entry.key,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _estimateRow(int index, BulkAddRow row) async {
    if (_submitting || _estimating.contains(row.resolved.parsed)) return;
    final controller = TextEditingController(
      text: '${row.resolved.parsed.query} ${row.amountText} ${row.unit}',
    );
    final description = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('AI 估算热量'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('填写品牌、规格和份量。将发送至当前 AI 服务，结果仅供本次记餐核对。'),
            Semantics(
              identifier: 'bulk-estimate-description',
              child: TextField(controller: controller, maxLines: 3),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('开始估算'),
          ),
        ],
      ),
    );
    // Dialog removal animates after its future completes.
    if (description == null || !mounted) return;
    setState(() => _estimating.add(row.resolved.parsed));
    final client = http.Client();
    try {
      final estimate = await AiMealNutritionEstimator(
        locator<AiCredentialStorage>(),
        client,
      ).estimate(description);
      if (mounted && !_submitting) {
        _bloc.add(
          EstimateRowEvent(index, row, estimate.meal, estimate.servingGrams),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      client.close();
      if (mounted) setState(() => _estimating.remove(row.resolved.parsed));
    }
  }

  void _showQuickAdd() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => QuickAddBottomSheet(
        intakeType: _selectedMealType ?? _args.intakeTypeEntity,
        day: _args.day,
        logTray: _args.logTray,
        // The reviewed rows join the list only when the batch is confirmed,
        // so logging this entry on its own would leave and lose them.
        addsToListOnly: true,
      ),
    );
  }

  /// Validate the whole batch, then write it.
  ///
  /// `MealDetailBloc.addIntake` calls `double.parse` with no guard, so a
  /// single bad row throws mid-loop and leaves the rows before it already
  /// written — a half-logged meal with no rollback. Checking every row up
  /// front is what makes the batch all-or-nothing.
  Future<void> _onSubmitPressed(BulkAddLoadedState state) async {
    if (_submitting ||
        state != _bloc.state ||
        (_pendingId != null && !state.fullyReviewed)) {
      return;
    }
    // Validate the whole batch before writing any of it. addIntake parses
    // the amount with `double.parse` and no guard, so one bad row would
    // otherwise throw mid-loop and leave the rows before it already
    // written, with no rollback.
    //
    // Every row is checked, and the loop no longer stops at the first
    // failure. It refuses the batch either way, so stopping early only
    // decided how many times the user has to submit it to find out what is
    // wrong: one field fixed, one more refusal, one more field. #1013.
    //
    // Indexed over `rows` rather than `loggableRows`, because the failures
    // are marked on the rows themselves and a filtered iterable cannot say
    // which row it came from.
    if (state.rows.isNotEmpty &&
        state.parseErrors.isEmpty &&
        state.source != BulkAddReadSource.photo) {
      unawaited(
        RecentBulkTextStore.save(
          _textController.text,
        ).catchError((Object _) {}),
      );
    }
    final invalid = <int, BulkAddQuantityError>{};
    final writes = <({BulkAddRow row, MealEntity meal, double amount})>[];
    for (var index = 0; index < state.rows.length; index++) {
      final row = state.rows[index];
      if (!row.willBeLogged) continue;

      final error = row.quantityError;
      if (error != null) {
        invalid[index] = error;
        continue;
      }
      // Cannot throw: `quantityError` returned null, which required this
      // same text to parse.

      // Store the value the intake is actually written with: nutriment
      // values are per gram/millilitre, so oz / fl.oz / serving have to be
      // converted first. Logging the raw amount stores 4 g for 4 oz.
      writes.add((
        row: row,
        meal: _compose(row).meal,
        amount: _compose(row).amount,
      ));
    }

    if (invalid.isNotEmpty) {
      setState(() {
        _quantityErrors
          ..clear()
          ..addAll(invalid);
      });
      // The marks are on the rows, and a row can be off screen — a button
      // that refuses in silence is the state this screen was already in.
      // Naming each food and its reason keeps the snackbar honest about how
      // many rows are waiting.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            // Bounded: nothing limits how many rows a paste produces, and a
            // snackbar does not scroll — an unbounded join would cover the
            // list the marks are on. The marks carry every failure; this
            // carries as many as fit and ellipsizes the rest.
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            invalid.entries
                .map(
                  (entry) =>
                      '${_rowTitle(state.rows[entry.key])}: '
                      '${_quantityErrorText(context, entry.value)}',
                )
                .join('\n'),
          ),
        ),
      );
      return;
    }

    final logTray = _args.logTray;
    if (logTray != null) {
      // The same validated rows, onto the list instead of into the diary.
      // The review this screen exists for (#599) has happened by now; the
      // list only defers the write.
      logTray.addAll([
        for (final write in writes)
          LogTrayItem(
            meal: write.meal,
            unit: storedUnit(write.row.effectiveUnit),
            amount: write.amount,
            amountLabel:
                '${write.row.amountText.trim()} '
                '${_unitLabel(context, write.row.effectiveUnit, write.row)}',
          ),
      ]);
      setState(() => _quantityErrors.clear());
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(S.of(context).logTrayAddedLabel)));
      Navigator.of(
        context,
      ).popUntil(namedRouteOrFirst(NavigationOptions.addMealRoute));
      return;
    }

    setState(() {
      _quantityErrors.clear();
      _submitting = true;
    });

    final pending = _pendingId;
    final mealDetailBloc = locator<MealDetailBloc>();
    try {
      // Sequential, not concurrent. The tracked-day totals are accumulated
      // with a read-modify-write, so overlapping writes lose updates and
      // the day silently under-counts.

      Future<void> save(int i) async {
        if (!mounted) throw StateError('已退出核对页');
        final write = writes[i];
        await mealDetailBloc.addIntake(
          context,
          // The suffix is a display device; the stored vocabulary stays
          // the closed set the export format and QR payload were written
          // against. #864 decision 3.
          storedUnit(write.row.effectiveUnit),
          write.amount.toString(),
          _selectedMealType ?? _args.intakeTypeEntity,
          write.meal,
          _args.day,
        );
      }

      if (pending != null && state.source == BulkAddReadSource.photo) {
        await PendingMealPhotoStore.saveBatch(
          id: pending,
          imagePath: _args.initialPhotoPath!,
          keys: [
            for (final w in writes)
              IdGenerator.getContentID(
                jsonEncode([
                  w.row.meal!.source.name,
                  w.row.meal!.code,
                  w.row.meal!.name,
                  w.amount,
                  storedUnit(w.row.effectiveUnit),
                ]),
              ),
          ],
          complete: state.fullyReviewed,
          write: save,
        );
      } else {
        for (var i = 0; i < writes.length; i++) {
          await save(i);
        }
      }
    } catch (e, stackTrace) {
      _log.severe('Bulk intake write failed', e, stackTrace);
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            pending == null
                ? S.of(context).bulkAddSearchFailedLabel
                : e is StateError
                ? e.message
                : '保存未完成，原图已保留。重试时会跳过已保存项。',
          ),
        ),
      );
      return;
    }

    if (!mounted) return;

    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(const RefreshCalendarDayEvent());

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.of(context).infoAddedIntakeLabel)));
    Navigator.of(
      context,
    ).popUntil(ModalRoute.withName(NavigationOptions.mainRoute));
  }
}

class _ReadProgress extends StatefulWidget {
  final bool ownServer;
  final VoidCallback cancel;
  const _ReadProgress({
    super.key,
    required this.ownServer,
    required this.cancel,
  });
  @override
  State<_ReadProgress> createState() => _ReadProgressState();
}

class _ReadProgressState extends State<_ReadProgress> {
  int stage = 0;
  late final Timer first, slow;
  @override
  void initState() {
    super.initState();

    first = Timer(const Duration(seconds: 8), () => setState(() => stage = 1));
    slow = Timer(const Duration(seconds: 20), () => setState(() => stage = 2));
  }

  @override
  void dispose() {
    first.cancel();
    slow.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stage > 0)
            Text(
              stage == 1 ? '正在分析菜品与份量…' : '响应较慢，可以继续等待或取消',
              textAlign: TextAlign.center,
            ),
          if (widget.ownServer)
            OwnServerWaitIndicator(onCancel: widget.cancel)
          else ...[
            const CircularProgressIndicator(),
            Semantics(
              identifier: 'bulk-cancel-read',
              child: TextButton(
                onPressed: widget.cancel,
                child: const Text('取消'),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
