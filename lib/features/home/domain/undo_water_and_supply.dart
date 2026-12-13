Future<bool> undoWaterAndSupply(
  Future<bool> Function() removeWater,
  Future<void> Function() restoreSupply,
) async {
  if (!await removeWater()) return false;
  await restoreSupply();
  return true;
}
