import 'duka_node.dart';

Future<List<int>> nativeArchive(
  String symbol,
  String kind,
  int start,
  int end,
) => DukaNode.archive(symbol, kind, start, end);
