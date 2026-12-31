(() => {
  const adFields = ["adPlacements", "adSlots", "playerAds", "adBreakHeartbeatParams"];
  const isObject = (value) => typeof value === "object" && value !== null;

  const isAdEntry = (entry) => entry?.command?.reelWatchEndpoint?.adClientParams?.isAd === true;

  let asksWithoutAds = true;
  let hasAsked = false;
  let videoToReload = null;
  const withSound = new Set();

  const noteRefusal = (value) => {
    if (!asksWithoutAds || !hasAsked || value.playabilityStatus?.status !== "UNPLAYABLE") return;
    asksWithoutAds = false;
    videoToReload = value.videoDetails?.videoId ?? null;
  };

  const keepSound = (value) => {
    if (withSound.has(value.videoDetails?.videoId)) delete value.playerConfig?.audioConfig?.muteOnStart;
  };

  const prune = (value, depth = 0) => {
    if (!isObject(value)) return value;
    if (Array.isArray(value)) {
      if (depth === 0) value.forEach((item) => prune(item, 1));
      return value;
    }
    noteRefusal(value);
    keepSound(value);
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

  const isPremium = () =>
    window.ytInitialData?.topbar?.desktopTopbarRenderer?.logo?.topbarLogoRenderer?.iconImage?.iconType ===
    "YOUTUBE_PREMIUM_LOGO";

  const isPreview = (request) => request.params?.startsWith?.("YAHIAQ") === true;

  const withoutAds = (body) => {
    if (!asksWithoutAds || !body?.context?.client || isPremium()) return body;
    const request = body.playerRequest ?? body;
    if (!request.playbackContext?.contentPlaybackContext) return body;
    if (isPreview(request)) {
      withSound.delete(request.videoId);
      return body;
    }
    hasAsked = true;
    withSound.add(request.videoId);
    const direct = { ...request, params: "eAFgAQ" };
    return body.playerRequest ? { ...body, playerRequest: direct } : direct;
  };

  JSON.stringify = new Proxy(JSON.stringify, {
    apply: (target, owner, [value, ...rest]) => Reflect.apply(target, owner, [withoutAds(value), ...rest]),
  });

  const pruneInitial = (value) => {
    if (value?.adPlacements || value?.adSlots) videoToReload = value.videoDetails?.videoId ?? null;
    return prune(value);
  };

  const reloadVideo = () => {
    if (!videoToReload || window.location?.pathname !== "/watch") return false;
    const player = document.querySelector("#movie_player");
    if (!player?.loadVideoById) return false;
    const id = videoToReload;
    videoToReload = null;
    if (player.getVideoData?.()?.video_id !== id) return false;
    player.loadVideoById(id, player.getPlayerResponse?.()?.playerConfig?.playbackStartConfig?.startSeconds ?? 0);
    return true;
  };

  const reloadBeforePlay = (video) => {
    if (!videoToReload || navigator.userActivation?.isActive || !video.closest?.("#movie_player")) return false;
    return reloadVideo();
  };

  HTMLMediaElement.prototype.play = new Proxy(HTMLMediaElement.prototype.play, {
    apply: (target, video, values) =>
      reloadBeforePlay(video)
        ? Promise.reject(new DOMException("The operation was aborted.", "AbortError"))
        : Reflect.apply(target, video, values),
  });

  document.addEventListener("loadstart", reloadVideo, true);

  for (const name of ["ytInitialPlayerResponse", "ytInitialReelWatchSequenceResponse"]) {
    let current = pruneInitial(window[name]);
    Object.defineProperty(window, name, {
      configurable: true,
      enumerable: true,
      get: () => current,
      set: (value) => {
        current = pruneInitial(value);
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
