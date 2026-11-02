///Representation of HLS / DASH audio track
class BetterPlayerAsmsAudioTrack {
  BetterPlayerAsmsAudioTrack({
    this.id,
    this.segmentAlignment,
    this.label,
    this.language,
    this.url,
    this.mimeType,
    this.isDefault = false,
    this.groupIndex,
    this.trackIndex,
    this.channels,
    this.bitrate,
    this.selected = false,
    this.supported = true,
    this.codecs,
  });

  /// A track the native player reported (any container: HLS/DASH renditions
  /// and the tracks inside MKV/MP4 files). [groupIndex]/[trackIndex] select
  /// it natively.
  factory BetterPlayerAsmsAudioTrack.fromNative(int order, Map<String, Object?> m) {
    int? i(String k) => (m[k] as num?)?.toInt();
    final channels = i('channels');
    final bitrate = i('bitrate');
    return BetterPlayerAsmsAudioTrack(
      id: order,
      label: (m['label'] as String?)?.trim().isEmpty ?? true ? null : (m['label'] as String).trim(),
      language: (m['language'] as String?)?.trim().isEmpty ?? true ? null : (m['language'] as String).trim(),
      mimeType: m['mimeType'] as String?,
      isDefault: m['isDefault'] == true,
      groupIndex: i('group'),
      trackIndex: i('track'),
      channels: channels != null && channels > 0 ? channels : null,
      bitrate: bitrate != null && bitrate > 0 ? bitrate : null,
      selected: m['selected'] == true,
      supported: m['supported'] != false,
      codecs: m['codecs'] as String?,
    );
  }

  ///Audio index in DASH xml or Id of track inside HLS playlist
  final int? id;

  ///segmentAlignment
  final bool? segmentAlignment;

  ///Description of the audio
  final String? label;

  ///Language code
  final String? language;

  ///Url of audio track
  final String? url;

  ///mimeType of the audio track
  final String? mimeType;

  ///If this audio track is marked as default in the source manifest.
  final bool isDefault;

  /// Native Player.currentTracks group index (native tracks only).
  final int? groupIndex;

  /// Track index inside [groupIndex] (native tracks only).
  final int? trackIndex;

  /// Audio channels (2, 6 for 5.1, 8 for 7.1), when known.
  final int? channels;

  /// Bits per second, when known.
  final int? bitrate;

  /// The native player plays this track now.
  final bool selected;

  /// This phone can decode it (false: no AC-3/DTS/… decoder; listed, not
  /// selectable).
  final bool supported;

  /// RFC 6381 codecs string ("ec-3", "mp4a.40.2"), when known.
  final String? codecs;

  bool get isNative => groupIndex != null && trackIndex != null;

  /// "5.1", "7.1", "Stereo", "Mono" or null.
  String? get channelLabel => switch (channels) {
    null => null,
    1 => 'Mono',
    2 => 'Stereo',
    6 => '5.1',
    8 => '7.1',
    final n => '$n ch',
  };

  /// "AAC", "AC-3", "E-AC-3", "DTS", "TrueHD", "Opus", "FLAC" or null.
  String? get codecLabel {
    final m = (mimeType ?? '').toLowerCase();
    if (m.isEmpty) return null;
    if (m.contains('eac3') || m.contains('ec-3') || m.contains('ec3')) return 'E-AC-3';
    if (m.contains('ac3') || m.contains('ac-3')) return 'AC-3';
    if (m.contains('truehd') || m.contains('true-hd')) return 'TrueHD';
    if (m.contains('dts')) return 'DTS';
    if (m.contains('mp4a') || m.contains('aac')) return 'AAC';
    if (m.contains('opus')) return 'Opus';
    if (m.contains('flac')) return 'FLAC';
    if (m.contains('vorbis')) return 'Vorbis';
    if (m.contains('mpeg')) return 'MP3';
    return null;
  }
}
