(() => {
  const hls = window.Hls;
  const audio = HTMLAudioElement.prototype;
  const media = HTMLMediaElement.prototype;
  const nativeSrc = Object.getOwnPropertyDescriptor(media, 'src');
  const nativeLoad = media.load;
  const nativeRemove = Element.prototype.removeAttribute;
  const nativeHlsSupported = !!audio.canPlayType.call(
    new Audio(),
    'application/vnd.apple.mpegurl',
  );
  const hlsJsSupported = !nativeHlsSupported && !!hls?.isSupported();

  const streams = new WeakMap();
  const mainListeners = new WeakSet();
  const hlsMarker = '#soundwave-hls';
  const mainMarker = '#soundwave-main';
  const mainHlsMarker = '#soundwave-main-hls';

  let mainAudio = null;
  let mainWaiting = false;

  function attachMainClockListeners(element) {
    mainAudio = element;
    mainWaiting = element.readyState < 3;
    if (mainListeners.has(element)) return;
    mainListeners.add(element);

    const setWaiting = () => {
      if (mainAudio === element) mainWaiting = true;
    };
    const clearWaiting = () => {
      if (mainAudio === element) mainWaiting = false;
    };
    element.addEventListener('waiting', setWaiting);
    element.addEventListener('stalled', setWaiting);
    element.addEventListener('loadstart', setWaiting);
    element.addEventListener('seeking', setWaiting);
    element.addEventListener('playing', clearWaiting);
    element.addEventListener('canplay', clearWaiting);
    element.addEventListener('canplaythrough', clearWaiting);
    element.addEventListener('seeked', clearWaiting);
    element.addEventListener('pause', clearWaiting);
    element.addEventListener('ended', clearWaiting);
  }

  function release(element) {
    const stream = streams.get(element);
    if (!stream) return;
    streams.delete(element);
    stream.player.destroy();
  }

  // Cung cấp vị trí thời gian THỰC trực tiếp từ phần tử <audio> đang phát
  // để tránh độ trễ/drift do just_audio_web không phát sự kiện khi timeupdate.
  window.__soundwaveReadClock = function () {
    const el = mainAudio;
    if (!el) return null;
    const ct = Number.isFinite(el.currentTime) ? Math.max(0, Math.round(el.currentTime * 1000)) : 0;
    const dur = Number.isFinite(el.duration) && el.duration > 0
      ? Math.round(el.duration * 1000)
      : -1;
    const paused = el.paused ? 1 : 0;
    const waiting = mainWaiting ? 1 : 0;
    const readyState = el.readyState | 0;
    const rate = Number.isFinite(el.playbackRate) && el.playbackRate > 0 ? el.playbackRate : 1;
    return `${ct}|${dur}|${paused}|${waiting}|${readyState}|${rate}`;
  };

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

      let isMain = false;
      let isHls = false;
      let cleanUrl = source;

      if (source.endsWith(mainHlsMarker)) {
        isMain = true;
        isHls = true;
        cleanUrl = source.slice(0, -mainHlsMarker.length);
      } else if (source.endsWith(mainMarker)) {
        isMain = true;
        cleanUrl = source.slice(0, -mainMarker.length);
      } else if (source.endsWith(hlsMarker)) {
        isMain = true;
        isHls = true;
        cleanUrl = source.slice(0, -hlsMarker.length);
      }

      if (isMain) {
        attachMainClockListeners(this);
      }

      if (!isHls || !hlsJsSupported) {
        nativeSrc.set.call(this, cleanUrl);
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
          nativeSrc.set.call(this, cleanUrl);
          nativeLoad.call(this);
        }
      });
      player.loadSource(cleanUrl);
      player.attachMedia(this);
    },
  });

  audio.load = function () {
    if (!streams.has(this)) nativeLoad.call(this);
  };
  audio.removeAttribute = function (name) {
    if (name.toLowerCase() === 'src') {
      release(this);
      if (mainAudio === this) {
        mainAudio = null;
        mainWaiting = false;
      }
    }
    nativeRemove.call(this, name);
  };
})();
