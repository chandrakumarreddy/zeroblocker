function pageHost(url) {
  try {
    const { protocol, hostname } = new URL(url);
    return protocol === "http:" || protocol === "https:" ? hostname.toLowerCase() : null;
  } catch {
    return null;
  }
}

function matchesDomain(host, pattern) {
  if (!pattern.endsWith(".*")) return host === pattern || host.endsWith(`.${pattern}`);
  const base = pattern.slice(0, -2);
  const labels = host.split(".");
  const isCountrySuffix = labels.length > 2 && labels.at(-1).length === 2 && labels.at(-2).length <= 3;
  return [1, 2].slice(0, isCountrySuffix ? 2 : 1).some((count) => {
    const name = labels.slice(0, -count).join(".");
    return name === base || name.endsWith(`.${base}`);
  });
}

function selectScriptlets(host, scriptlets) {
  const name = host.replace(/^www\./, "");
  return scriptlets.filter(
    ({ domains, excludedDomains }) =>
      (domains.length === 0 || domains.some((domain) => matchesDomain(name, domain))) &&
      !excludedDomains.some((domain) => matchesDomain(name, domain)),
  );
}

function emptyTabState() {
  return { count: 0, categories: {}, unsupported: 0 };
}

function addMatches(state, matches) {
  for (const { host, category } of matches) {
    const hosts = (state.categories[category] ??= {});
    hosts[host] = (hosts[host] ?? 0) + 1;
    state.count += 1;
  }
  return state;
}

function whitelistPattern(host) {
  return /^[\d.]+$/.test(host) ? `*://${host}/*` : `*://*.${host}/*`;
}

function builtInScripts({ isProtectionOn, whitelist, blocksVideoAds }, isFingerprintingOn) {
  if (!isProtectionOn) return [];
  const excludeMatches = whitelist.map(whitelistPattern);
  const common = {
    runAt: "document_start",
    world: "MAIN",
    ...(excludeMatches.length > 0 && { excludeMatches }),
  };
  return [
    blocksVideoAds && {
      id: "youtube",
      js: ["youtube.js"],
      matches: ["*://*.youtube.com/*", "*://*.youtube-nocookie.com/*"],
      ...common,
    },
    isFingerprintingOn && { id: "fingerprint", js: ["fingerprint.js"], matches: ["*://*/*"], ...common },
  ].filter(Boolean);
}
