import '../../core/core.dart';

/// What the addons between them offered, indexed by source.
///
/// Two listings are the same source when they are the same *content*, not
/// when they look alike. The key is [StreamInfo.sourceKey]: an info hash and
/// a file index for a torrent, the URL for a direct one. The download path
/// already keys a pin by the same identity. Two different releases with the
/// same resolution and the same size are two sources and stay two rows.
///
/// A source several listings name is worth collapsing for two reasons:
///
/// - the list says the same thing twice, which is what a viewer sees; and
/// - the listings often carry *different* `announce` sets, and the union of
///   them is a strictly better torrent to hand the server. [merged] is what
///   makes that union reach playback and downloads: the row that survives
///   plays with every tracker anybody named.
///
/// Which addons offered it is kept too ([alsoFrom]), because a row that
/// silently swallowed another addon's answer would be hiding an option.
/// Addons are held by the name the list shows. So an addon installed twice
/// (two configurations of one Torrentio) is one name and collapses without a
/// word: that is the addon repeating itself, not two answers.
final class StreamSourceIndex {
  const StreamSourceIndex._(this._sources, this._unkeyed);

  /// Reads every listing in list order. [alsoFrom] names them in that order,
  /// and the trackers are merged in it.
  factory StreamSourceIndex.of(
    Iterable<({String addon, StreamInfo stream})> listings,
  ) {
    final sources = <String, _SharedSource>{};
    final unkeyed = <StreamInfo>[];
    for (final listing in listings) {
      final key = listing.stream.sourceKey;
      if (key == null) {
        unkeyed.add(listing.stream);
        continue;
      }
      (sources[key] ??= _SharedSource()).add(listing.addon, listing.stream);
    }
    return StreamSourceIndex._(sources, unkeyed);
  }

  final Map<String, _SharedSource> _sources;

  /// The listings with no [StreamInfo.sourceKey]. Nothing says two of them
  /// are the same, so each is a source of its own. An archive the server
  /// unpacks (`rarUrls` and the like) is one, and it plays.
  final List<StreamInfo> _unkeyed;

  /// How many distinct sources were listed, however many addons listed
  /// them and however many times: what a collapsed sources rung counts.
  int get length => _sources.length + _unkeyed.length;

  /// How many of them can be played here: a source counts when any addon's
  /// listing of it is one a press does something with
  /// ([StreamInfo.isPlayable]). A link that only opens in another app, or a
  /// kind this app does not know, is listed and is not one of these.
  int get playable =>
      _sources.values.where((source) => source.isPlayable).length +
      _unkeyed.where((stream) => stream.isPlayable).length;

  /// [stream] carrying every tracker any listing of the same source named,
  /// first seen first and each one once. [stream] itself when that is
  /// already what it carries.
  StreamInfo merged(StreamInfo stream) {
    final source = _sourceOf(stream);
    return source == null ? stream : stream.withTrackers(source.trackers);
  }

  /// The other addons that offered this source, in listing order. Empty when
  /// [addon] is the only one that did, even when it offered it more than
  /// once.
  List<String> alsoFrom(String addon, StreamInfo stream) => [
    for (final name in _sourceOf(stream)?.addons ?? const <String>[])
      if (name != addon) name,
  ];

  _SharedSource? _sourceOf(StreamInfo stream) {
    final key = stream.sourceKey;
    return key == null ? null : _sources[key];
  }
}

/// One source as every listing of it described it.
final class _SharedSource {
  /// The addons that offered it, distinct and in listing order.
  final List<String> addons = [];

  /// Their trackers, unioned: first seen wins its place, and none twice.
  final List<String> trackers = [];
  final Set<String> _seen = {};

  /// Whether any listing of this source can be played here.
  bool isPlayable = false;

  void add(String addon, StreamInfo stream) {
    if (stream.isPlayable) isPlayable = true;
    if (!addons.contains(addon)) addons.add(addon);
    for (final tracker in stream.trackers) {
      if (_seen.add(tracker)) trackers.add(tracker);
    }
  }
}

/// How a row says the same source came from somewhere else too.
String alsoFromLabel(List<String> addons) => 'Also from ${addons.join(', ')}';
