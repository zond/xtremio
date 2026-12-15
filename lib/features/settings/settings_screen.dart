import 'package:material_ui/material_ui.dart';

import '../../core/core.dart';
import '../../widgets/explained.dart';
import '../../widgets/internet_status_tile.dart';
import '../../widgets/readout.dart';
import '../addons/addons_screen.dart';
import '../credits/tmdb_logo.dart';
import '../credits/xtremio_credits.dart';
import '../dev/dev_streams.dart';
import '../diagnostics/clear_cache.dart';
import '../diagnostics/diagnostics_screen.dart';
import '../diagnostics/server_storage_screen.dart';
import '../downloads/download_labels.dart';
import '../downloads/downloads_screen.dart';
import '../local/desktop_local_media_source.dart';
import '../local/local_folders_section.dart';
import '../local/local_media.dart';
import '../player/player_screen.dart';
import '../update/app_updates.dart';
import '../update/check_for_updates_tile.dart';
import 'account_section.dart';
import 'xervice_section.dart';
import 'core_settings.dart';

/// Settings: the account ([AccountSection] over `ctx.profile`), the ways to
/// the Addons and Downloads screens, the controls over
/// `ctx.profile.settings` (Player,
/// Subtitles, Interface, Streaming server; every change is one
/// `UpdateSettings` with the whole map and that key changed), the state of
/// the streaming server (from the `streaming_server` model field) and the
/// core.
///
/// Nothing here draws a focus indicator of its own. Every control is a Material
/// one on the app's own surface, so what marks the row the remote is on is the
/// theme floor (`FocusTheme`), which fills it. Deliberately only that: a
/// settings row that grew and cast a shadow as the D-pad walked a screenful of
/// them would overlap the rows above and below it on every press. That is the
/// reason `FocusTreatment` has two values.
///
/// Every control: and that was the hole. A row with no `onTap` is no control,
/// takes no focus, and is therefore jumped over by a remote. On a television
/// the scroll view follows focus, so a row that is jumped over is a row the
/// screen never scrolls to. The status of the server, the health of the DHT,
/// the core's schema version: three lines a viewer came here to read, and the
/// last of them sat under the fold with nothing able to bring it up. Those are
/// [Readout]s now, which are stops wearing the ring alone. They are marked,
/// because the remote is standing there, and not filled, because pressing one
/// does nothing. The section headers are not: a header is a label on the row
/// below it, and that row is a stop whose own reveal brings the header on
/// screen with it.
///
/// Every row is its title. What it means opens from its icon, or from a held
/// OK on a television ([Explained]). A row whose second line is state (the
/// server's status, the DHT's health, a version) keeps that line, because a
/// value is not an explanation.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.dhtStatus,
    this.portForwardingStatus,
    this.pickFolder = pickFolderWithTheSystem,
    this.cache = const ServerClient(),
  });

  /// Where the Peer discovery row's [DhtStatus] comes from
  /// (`ServerClient().dhtStatus` when absent). It is a plain function, the way
  /// `PlaybackScope.dhtStatus` is, so a widget test can hand over one that
  /// returns a chosen state or throws instead of reaching FFI.
  final DhtStatus Function()? dhtStatus;

  /// Where the Incoming connections row's [PortForwardingStatus] comes from
  /// (`ServerClient().portForwardingStatus` when absent), injectable the same
  /// way as [dhtStatus].
  final PortForwardingStatus Function()? portForwardingStatus;

  /// Asks for a folder to find local videos in; a test answers one.
  final FolderPicker pickFolder;

  /// What "Clear the cache" asks; a widget test hands over a fake.
  final ServerCacheControl cache;

  /// What Open source licences says the app is under.
  static const String licencesExplanation =
      'The code is MIT. The app you install is GPL-3.0-or-later. Open this '
      'to read every licence.';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// `SettingsScreen.dhtStatus`'s default: the embedded server over FFI.
DhtStatus _defaultDhtStatus() => const ServerClient().dhtStatus;

/// `SettingsScreen.portForwardingStatus`'s default: the embedded server over
/// FFI.
PortForwardingStatus _defaultPortForwardingStatus() =>
    const ServerClient().portForwardingStatus;

class _SettingsScreenState extends State<SettingsScreen> {
  CoreFieldNotifier? _server;
  CoreFieldNotifier? _ctx;

  /// The DHT's status, read alongside the streaming-server row above it, on the
  /// same `NewState`-triggered pull [_server] already does and never on a timer
  /// of its own. Null both before the first pull lands and whenever the read
  /// itself throws. Either way the row shows a quiet "Unknown" rather than an
  /// error.
  DhtStatus? _dht;

  /// Whether people can connect in through the router, read with [_dht] on the
  /// same pull and null on the same terms.
  PortForwardingStatus? _forwarding;

  /// Every value a control has sent in `UpdateSettings` that no `ctx` pull
  /// has shown yet, by key. Laid over the settings the pull brought, it is
  /// what the controls show and what the next write builds on, so two
  /// changes in a row do not send the pre-first-change map.
  ///
  /// A value goes when a pull shows it, and not merely when a pull lands:
  /// a pull asked for before the `UpdateSettings` was handled answers the
  /// settings from before it, and taken as the authority it snapped the
  /// control back and had the next change send the old value again.
  final Map<String, Object?> _unconfirmed = {};

  /// The app's own preferences, for "Buffer ahead". From the [PrefsScope] the
  /// app puts above every screen. A screen mounted without one (a widget test
  /// that does not care where the choice goes) gets [_ownPrefs], which persists
  /// nothing.
  AppPrefs? _prefsOrNull;
  AppPrefs? _ownPrefs;

  AppPrefs get _prefs => _prefsOrNull!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = CoreScope.of(context);
    if (_server?.client != client) {
      _server?.dispose();
      _ctx?.removeListener(_onCtx);
      _ctx?.dispose();
      _server = CoreFieldNotifier(client, CoreField.streamingServer)
        ..addListener(_onServer);
      _ctx = CoreFieldNotifier(client, CoreField.ctx)..addListener(_onCtx);
    }
    // Reading the scope here is what subscribes to it, so a choice changed
    // in the player is already shown when this screen comes back.
    final prefs =
        PrefsScope.maybeOf(context) ?? (_ownPrefs ??= AppPrefs.inMemory());
    if (_prefsOrNull != prefs) {
      _prefsOrNull?.removeListener(_onPrefs);
      _prefsOrNull = prefs..addListener(_onPrefs);
    }
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  /// A `ctx` pull landed: what it shows of the values sent is confirmed,
  /// and the engine is the authority for those again.
  void _onCtx() {
    if (!mounted || _unconfirmed.isEmpty) return;
    final landed = _settingsOf(_ctx?.value)?.json;
    if (landed == null) return;
    final confirmed = [
      for (final MapEntry(:key, :value) in _unconfirmed.entries)
        if (landed[key] == value) key,
    ];
    if (confirmed.isEmpty) return;
    setState(() => confirmed.forEach(_unconfirmed.remove));
  }

  /// The streaming-server field pulled (or failed to): piggyback the DHT and
  /// router reads on that same trigger rather than giving them a poll of
  /// their own.
  void _onServer() {
    final dht = _readOrNull(widget.dhtStatus ?? _defaultDhtStatus);
    final forwarding = _readOrNull(
      widget.portForwardingStatus ?? _defaultPortForwardingStatus,
    );
    if (!mounted) return;
    setState(() {
      _dht = dht;
      _forwarding = forwarding;
    });
  }

  /// What [read] answers, or null when it throws.
  static T? _readOrNull<T>(T Function() read) {
    try {
      return read();
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _server?.removeListener(_onServer);
    _server?.dispose();
    _ctx?.removeListener(_onCtx);
    _ctx?.dispose();
    _prefsOrNull?.removeListener(_onPrefs);
    _ownPrefs?.dispose();
    super.dispose();
  }

  /// The profile settings of the `ctx` state, or null while unknown.
  static ProfileSettings? _settingsOf(Map<String, dynamic>? ctx) {
    if (ctx == null) return null;
    final settings = ProfileState.fromCtx(ctx).settings;
    return settings.isEmpty ? null : settings;
  }

  /// One setting changed: `UpdateSettings` with the whole map, as the engine
  /// has no per-field defaults. The value is [_unconfirmed] until a pull shows
  /// it.
  void _updateSetting(ProfileSettings settings, String key, Object? value) {
    final next = settings.withValue(key, value);
    setState(() => _unconfirmed[key] = value);
    CoreScope.of(context).dispatch(CoreActions.updateSettings(next));
  }

  /// [build] over the current settings, or the pending indicator until the
  /// `ctx` field has arrived (no control may write a partial map).
  Widget _withSettings(
    Widget Function(ProfileSettings settings, SettingWriter write) build,
  ) => ValueListenableBuilder<Map<String, dynamic>?>(
    valueListenable: _ctx!,
    builder: (context, ctx, _) {
      final landed = _settingsOf(ctx);
      if (landed == null) return const _SettingsPending();
      final settings = _unconfirmed.isEmpty
          ? landed
          : ProfileSettings({...landed.json, ..._unconfirmed});
      return build(
        settings,
        (key, value) => _updateSetting(settings, key, value),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final initInfo = CoreScope.initInfoOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        // The default cache extent (250px) only pre-builds a couple of screens'
        // worth around the viewport. A D-pad's directional focus move only ever
        // considers *built* widgets. So a jump from one focusable tile, over
        // several informational rows with no `onTap` (Status, Peer discovery,
        // the core-schema line), to the next focusable one below (Diagnostics)
        // can land on nothing at all if that next tile has not been built yet.
        // This screen's whole content is short and fixed, so building
        // generously ahead costs nothing.
        scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
        children: [
          const _SectionHeader('Account'),
          AccountSection(ctx: _ctx!),
          XerviceSection(ctx: _ctx!),
          const _SectionHeader('Addons'),
          Explained(
            title: 'Addons',
            explanation:
                'The addons you have installed, and more you can add. '
                'Addons find what there is to watch and where to stream it.',
            child: ListTile(
              leading: const ExplainIcon(Icon(Icons.extension_outlined)),
              title: const Text('Addons'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AddonsScreen()),
              ),
            ),
          ),
          const _SectionHeader('Downloads'),
          Explained(
            title: 'Downloads',
            // Not "and where": a download has no place of its own, and the
            // one root every torrent byte is under is named and moved in
            // Server storage below.
            explanation:
                'The titles you keep on this device, to watch without a '
                'connection.',
            child: ListTile(
              leading: const ExplainIcon(Icon(Icons.download_outlined)),
              title: const Text('Downloads'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(DownloadsScreen.route()),
            ),
          ),
          // On a desktop only: Android finds this device's videos in its
          // media index, with nothing to choose.
          if (LocalMediaScope.maybeOf(context) case final media?
              when media.source is DesktopLocalMediaSource) ...[
            const _SectionHeader('Local'),
            LocalFoldersSection(
              prefs: _prefs,
              media: media,
              pickFolder: widget.pickFolder,
              access: (media.source as DesktopLocalMediaSource).folderAccess,
            ),
          ],
          const _SectionHeader('Player'),
          // Not a `profile.settings` field, so it is outside `_withSettings`
          // and shows whether or not the `ctx` field has arrived.
          BufferAheadSection(prefs: _prefs),
          _withSettings(
            (settings, write) =>
                PlayerSettingsSection(settings: settings, onSetting: write),
          ),
          const _SectionHeader('Subtitles'),
          _withSettings(
            (settings, write) =>
                SubtitlesSettingsSection(settings: settings, onSetting: write),
          ),
          const _SectionHeader('Interface'),
          // The app's own preference, and a television's only, so it is
          // outside `_withSettings` like "Buffer ahead" above.
          FocusEmphasisSection(prefs: _prefs),
          _withSettings(
            (settings, write) =>
                InterfaceSettingsSection(settings: settings, onSetting: write),
          ),
          const _SectionHeader('Streaming server'),
          // No choice of server: the embedded one is the only one this app
          // streams from, and the status line below says where it is
          // (`core::pin_to_embedded` on the Rust side).
          // The app's own preference again, so it is outside `_withSettings`
          // like "Buffer ahead": what it feeds is the embedded server's
          // `seedingEnabled`, not a `profile.settings` field, and the
          // policy that sends it reads the preferences directly.
          IdleSharingSection(prefs: _prefs),
          ValueListenableBuilder<Map<String, dynamic>?>(
            valueListenable: _server!,
            builder: (context, state, _) {
              final settings = state?['settings'] as Map<String, dynamic>?;
              final status = _server!.lastError != null
                  ? 'Unavailable (${_server!.lastError})'
                  : switch (settings?['type']) {
                      'Ready' => 'Ready',
                      'Loading' => 'Connecting…',
                      'Err' => 'Error: ${settings?['content']}',
                      _ => 'Unknown',
                    };
              final url = state?['baseUrl'] as String?;
              // The line under the title is the server's state, not an
              // explanation, so it stays.
              return Explained(
                title: 'Status',
                explanation:
                    'Xtremio plays through a streaming server of its own. '
                    'This says whether it is running, and its address.',
                child: Readout(
                  child: ListTile(
                    leading: ExplainIcon(
                      Icon(
                        settings?['type'] == 'Ready'
                            ? Icons.check_circle_outline
                            : Icons.hourglass_empty,
                      ),
                    ),
                    title: const Text('Status'),
                    subtitle: Text(url == null ? status : '$status · $url'),
                  ),
                ),
              );
            },
          ),
          // Where the bytes go, what they cost and the one way to ask for room
          // back: one root and one screen for all of it. It sits here rather
          // than with the developer tools, because moving it is an ordinary
          // thing to want, not a debug task.
          Explained(
            title: 'Server storage',
            explanation:
                'Where Xtremio keeps what it fetches to play, and how much '
                'room that takes. You can move it and free space there.',
            child: ListTile(
              leading: const ExplainIcon(Icon(Icons.sd_storage_outlined)),
              title: const Text('Server storage'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ServerStorageScreen(client: widget.cache),
                ),
              ),
            ),
          ),
          // The one way to get everything back at once, whatever is
          // playing: it stops streams, so it asks first. Beside Server
          // storage, whose gentle clean never stops anything.
          ClearCacheTile(client: widget.cache),
          // Directly under the server's own status: the DHT is a peer *source*
          // for that server, not a requirement (a torrent with working trackers
          // downloads fine without one). So this shows health in both
          // directions rather than only ever flagging a fault: a bootstrapped
          // DHT's node count, and a never-bootstrapped one's plain explanation.
          // `DhtStatus.healthLine` is the one place the wording lives.
          // Diagnostics reads the same `unavailableMessage` constant it
          // composes with.
          Explained(
            title: 'Peer discovery',
            explanation:
                'How Xtremio finds more people to download a torrent from. '
                'Trackers find people too, so a torrent can play without '
                'it.',
            child: Readout(
              child: ListTile(
                leading: const ExplainIcon(Icon(Icons.hub_outlined)),
                title: const Text('Peer discovery'),
                subtitle: Text(_dht?.healthLine ?? 'Unknown'),
              ),
            ),
          ),
          // Beside peer discovery because it is the other half of the same
          // question: discovery is who this device finds, this is who can find
          // it. `PortForwardingStatus.line` is the one place the wording
          // lives, shared with the player's stats panel and Diagnostics.
          Explained(
            title: 'Incoming connections',
            explanation:
                'Whether other people can connect to this device to share a '
                'torrent. Xtremio asks your router to open a port while it '
                'runs. Downloads work either way.',
            child: Readout(
              child: ListTile(
                leading: const ExplainIcon(Icon(Icons.router_outlined)),
                title: const Text('Incoming connections'),
                subtitle: Text(_forwarding?.line ?? 'Unknown'),
              ),
            ),
          ),
          // Last in the section: not the server's own state but whether the
          // app reaches the internet, and from which address and country.
          const InternetStatusTile(),
          const _SectionHeader('Core'),
          Explained(
            title: 'stremio-core storage schema',
            explanation:
                'The version of the format your data is stored in. It '
                'helps in a bug report.',
            child: Readout(
              child: ListTile(
                leading: const ExplainIcon(Icon(Icons.memory_outlined)),
                title: const Text('stremio-core storage schema'),
                subtitle: Text(
                  initInfo == null ? 'unknown' : 'v${initInfo.schemaVersion}',
                ),
              ),
            ),
          ),
          const _SectionHeader('About'),
          if (AppUpdatesScope.maybeOf(context) case final updates?)
            CheckForUpdatesTile(updates: updates),
          Explained(
            title: 'Open source licences',
            // What a compiled Xtremio is under, and why: the embedded
            // server links unrar-rs (GPL-3.0-or-later) so a RAR archive in
            // a torrent can be played, and unrar-rs asks that a binary
            // reproduce its licence. See lib/core/bundled_licenses.dart.
            explanation: SettingsScreen.licencesExplanation,
            child: ListTile(
              key: const ValueKey('setting-licences'),
              leading: const ExplainIcon(Icon(Icons.description_outlined)),
              title: const Text('Open source licences'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Xtremio',
                applicationLegalese:
                    'The code is MIT. The app you install is '
                    'GPL-3.0-or-later, because its streaming server '
                    'includes unrar-rs.',
              ),
            ),
          ),
          // TMDB's terms ask for its name and this notice, word for word,
          // from an app that shows its data.
          Explained(
            title: 'Cast and crew from TMDB',
            explanation:
                'The full cast and crew of a title, and the page about a '
                'person, come from TMDB. It is a film database that its '
                'users write.',
            child: Readout(
              child: ListTile(
                key: const ValueKey('setting-tmdb'),
                leading: const ExplainIcon(Icon(Icons.groups_outlined)),
                title: const Text('Cast and crew from TMDB'),
                subtitle: const Text(tmdbNotice),
                trailing: const TmdbLogo(height: 20),
              ),
            ),
          ),
          const _SectionHeader('Developer'),
          // The app's own preference, so it is outside `_withSettings` like
          // "Share while idle": what it feeds is the embedded server's
          // `diagnosticsTrace` and the next player's log level.
          VerboseDiagnosticsSection(prefs: _prefs),
          Explained(
            title: 'Diagnostics',
            explanation:
                'Shows what Xtremio has logged lately. You can copy it into '
                'a bug report.',
            child: ListTile(
              leading: const ExplainIcon(Icon(Icons.bug_report_outlined)),
              title: const Text('Diagnostics'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DiagnosticsScreen(),
                ),
              ),
            ),
          ),
          const _DevPlayTile(
            icon: Icons.cloud_download_outlined,
            title: 'Play test torrent',
            explanation:
                'Plays Big Buck Bunny, a free test film, from a torrent. It '
                'shows whether playback works without any addon.',
            stream: DevStreams.bigBuckBunnyTorrent,
          ),
          const _DevPlayTile(
            icon: Icons.link,
            title: 'Play test HTTP stream',
            explanation:
                'Plays Big Buck Bunny, a free test film, straight from a web '
                'address. It shows whether playback works without any addon.',
            stream: DevStreams.bigBuckBunnyHttp,
          ),
          const _DevDownloadTile(),
        ],
      ),
    );
  }
}

/// Plays a hand-built stream through the same core Player path an addon
/// stream takes, so playback can be proven without any addon. Ships in
/// release builds: it is how the owner reproduces a playback failure on the
/// device it happened on. The content is public-domain test footage and the
/// explanation says so.
class _DevPlayTile extends StatelessWidget {
  const _DevPlayTile({
    required this.icon,
    required this.title,
    required this.explanation,
    required this.stream,
  });

  final IconData icon;
  final String title;
  final String explanation;
  final Map<String, dynamic> stream;

  @override
  Widget build(BuildContext context) => Explained(
    title: title,
    explanation: explanation,
    child: ListTile(
      leading: ExplainIcon(Icon(icon)),
      title: Text(title),
      trailing: const Icon(Icons.play_arrow),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: PlayerScreen.routeName),
          builder: (_) => PlayerScreen(stream: stream),
        ),
      ),
    ),
  );
}

/// Keeps the test torrent on the device through the same `DownloadsClient` a
/// stream tile's download button uses, so the download path can be proven on a
/// device with no addon installed. The entry lands in the registry under a meta
/// id of its own, which is also what removes it again from the Downloads
/// screen. That removal asks the same confirmation every other removal asks
/// for, which is why this is safe to ship.
class _DevDownloadTile extends StatelessWidget {
  const _DevDownloadTile();

  /// What the entry is keyed by: a hand-built stream belongs to no meta, so
  /// it names itself.
  static const String metaId = 'dev:bigbuckbunny';

  static const String title = 'Download test torrent';

  @override
  Widget build(BuildContext context) => Explained(
    title: title,
    explanation:
        'Downloads Big Buck Bunny, a free test film, to this device. It '
        'shows whether downloads work without any addon.',
    child: ListTile(
      leading: const ExplainIcon(Icon(Icons.download_outlined)),
      title: const Text(title),
      trailing: const Icon(Icons.download),
      onTap: () => _start(context),
    ),
  );

  /// The same call the download button makes, with the little the dev
  /// stream knows about itself: no meta snapshot and no addon requests, so
  /// the row renders and plays but records no library progress.
  Future<void> _start(BuildContext context) async {
    final client = DownloadsScope.maybeOf(context);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    DownloadAddResult? result;
    Object? thrown;
    try {
      result = await client.add(
        DownloadRequest(
          metaId: metaId,
          videoId: metaId,
          type: 'movie',
          name: DevStreams.bigBuckBunnyTorrent['name'] as String,
          stream: StreamInfo(DevStreams.bigBuckBunnyTorrent),
        ),
      );
    } catch (error) {
      thrown = error;
    }
    final failure = result?.error;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          thrown != null
              ? 'The test download could not be started.'
              : failure != null
              ? downloadFailureMessage(failure)
              : 'Downloading the test torrent.',
        ),
      ),
    );
  }
}

/// Shown in place of a settings section until the `ctx` field is in (a
/// moment after start-up). Deliberately static: nothing here animates.
class _SettingsPending extends StatelessWidget {
  const _SettingsPending();

  @override
  Widget build(BuildContext context) => const ListTile(
    leading: Icon(Icons.hourglass_empty),
    title: Text('Loading settings…'),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}
