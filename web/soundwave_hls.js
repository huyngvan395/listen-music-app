(() => {
  const hls = window.Hls;
  const audio = HTMLAudioElement.prototype;
  const media = HTMLMediaElement.prototype;
  if (audio.canPlayType.call(new Audio(), 'application/vnd.apple.mpegurl') ||
      !hls?.isSupported()) {
    return;
  }

  // just_audio_web owns the audio element. Adapt only explicitly tagged URLs
  // so progressive playback and ambient audio still use the browser directly.
  const nativeSrc = Object.getOwnPropertyDescriptor(media, 'src');
  const nativeLoad = media.load;
  const nativeRemove = Element.prototype.removeAttribute;
  const streams = new WeakMap();
  const marker = '#soundwave-hls';

  function release(element) {
    const stream = streams.get(element);
    if (!stream) return;
    streams.delete(element);
    stream.player.destroy();
  }

  Object.defineProperty(audio, 'src', {
    ...nativeSrc,
    get() {
      return streams.get(this)?.source ?? nativeSrc.get.call(this);
    },
    set(source) {
      source = String(source);
      if (source.startsWith('blob:') && streams.has(this)) {
        nativeSrc.set.call(this, source);
        return;
      }
      release(this);
      if (!source.endsWith(marker)) {
        nativeSrc.set.call(this, source);
        return;
      }

      const player = new hls({
        enableWorker: true,
        lowLatencyMode: false,
        startPosition: -1,
      });
      streams.set(this, { source, player });
      player.on(hls.Events.ERROR, (_, data) => {
        if (data.fatal && streams.get(this)?.player === player) {
          release(this);
          // Fall back to the native element so just_audio receives a MediaError.
          nativeSrc.set.call(this, source);
          nativeLoad.call(this);
        }
      });
      player.loadSource(source.slice(0, -marker.length));
      player.attachMedia(this);
    },
  });

  audio.load = function () {
    if (!streams.has(this)) nativeLoad.call(this);
  };
  audio.removeAttribute = function (name) {
    if (name.toLowerCase() === 'src') release(this);
    nativeRemove.call(this, name);
  };
})();
