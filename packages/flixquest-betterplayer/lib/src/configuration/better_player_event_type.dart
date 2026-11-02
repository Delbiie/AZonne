///Supported event types
enum BetterPlayerEventType {
  initialized,
  preRollEnded,
  play,
  pause,
  seekTo,
  openFullscreen,
  hideFullscreen,
  setVolume,
  progress,
  finished,
  exception,
  controlsVisible,
  controlsHiddenStart,
  controlsHiddenEnd,
  setSpeed,
  changedSubtitles,
  changedTrack,
  changedPlayerVisibility,
  changedResolution,
  pipStart,
  pipStop,
  setupDataSource,
  bufferingStart,
  bufferingUpdate,
  bufferingEnd,
  changedPlaylistItem,

  /// A batch of network bytes the player downloaded. Parameters: `bytes`, the
  /// batch, and `totalBytes`, everything counted so far.
  networkUsage,

  /// The audio tracks the player offers (or the selected one) changed.
  /// Parameters: `tracks`, the count.
  audioTracksChanged,

  /// An audio track was selected. Parameters: `language`, `label`, and
  /// `byUser`: true when the viewer picked it in the controls.
  changedAudioTrack,
}
