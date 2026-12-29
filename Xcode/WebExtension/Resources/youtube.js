(() => {
  const adFields = ["adPlacements", "adSlots", "playerAds", "adBreakHeartbeatParams"];
  const isObject = (value) => typeof value === "object" && value !== null;

  const isAdEntry = (entry) => entry?.command?.reelWatchEndpoint?.adClientParams?.isAd === true;

  const prune = (value, depth = 0) => {
    if (!isObject(value)) return value;
    if (Array.isArray(value)) {
      if (depth === 0) value.forEach((item) => prune(item, 1));
      return value;
    }
    for (const field of adFields) {
      if (field in value) delete value[field];
    }
    if (Array.isArray(value.entries) && value.entries.some(isAdEntry)) {
      value.entries = value.entries.filter((entry) => !isAdEntry(entry));
    }
    if (depth < 2) prune(value.playerResponse, 2);
    return value;
  };

  JSON.parse = new Proxy(JSON.parse, {
    apply: (target, owner, values) => prune(Reflect.apply(target, owner, values)),
  });

  Response.prototype.json = new Proxy(Response.prototype.json, {
    apply: (target, owner, values) => Reflect.apply(target, owner, values).then((value) => prune(value)),
  });

  for (const name of ["ytInitialPlayerResponse", "ytInitialReelWatchSequenceResponse"]) {
    let current = prune(window[name]);
    Object.defineProperty(window, name, {
      configurable: true,
      enumerable: true,
      get: () => current,
      set: (value) => {
        current = prune(value);
      },
    });
  }

  const skipAd = () => {
    const player = document.querySelector(".html5-video-player.ad-showing");
    if (!player) return;
    const video = player.querySelector("video");
    if (video && Number.isFinite(video.duration) && video.currentTime < video.duration - 0.1) {
      video.currentTime = video.duration;
    }
    player.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern")?.click();
  };

  for (const type of ["loadedmetadata", "durationchange", "playing", "timeupdate"]) {
    document.addEventListener(type, skipAd, true);
  }

  const styles = new CSSStyleSheet();
  styles.replaceSync(`
    ytd-ad-slot-renderer,
    ytd-in-feed-ad-layout-renderer,
    ytd-display-ad-renderer,
    ytd-promoted-sparkles-web-renderer,
    ytm-promoted-sparkles-web-renderer,
    ytd-rich-item-renderer:has(ytd-ad-slot-renderer),
    #masthead-ad,
    #player-ads,
    .ytp-ad-overlay-container {
      display: none !important;
    }
  `);
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, styles];
})();
