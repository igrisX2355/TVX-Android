import 'dart:convert';

Map<String, dynamic>? accountWorkspaceSnapshot(
  Map? snapshots,
  String? accountId,
) {
  if (accountId == null) return null;
  final snapshot = snapshots?[accountId];
  if (snapshot is! Map) return null;
  return Map<String, dynamic>.from(jsonDecode(jsonEncode(snapshot)) as Map);
}

void saveAccountWorkspaceSnapshot(
  Map<String, dynamic> snapshots,
  String accountId,
  Map<String, dynamic> snapshot,
) {
  snapshots[accountId] = jsonDecode(jsonEncode(snapshot));
}
