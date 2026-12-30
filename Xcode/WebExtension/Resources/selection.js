function pageHost(url) {
  try {
    const { protocol, hostname } = new URL(url);
    return protocol === "http:" || protocol === "https:" ? hostname.toLowerCase() : null;
  } catch {
    return null;
  }
}

function isRecaptchaFrame(url) {
  const { hostname, pathname } = new URL(url);
  return matchesDomain(hostname, "google.com") && pathname.startsWith("/recaptcha/");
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
  for (const { url, category } of matches) {
    const group = (state.categories[category] ??= { count: 0, urls: [] });
    group.count += 1;
    state.count += 1;
    const shown = url.slice(0, 500);
    if (group.urls.length < 100 && !group.urls.includes(shown)) group.urls.push(shown);
  }
  return state;
}

function badgeText(count) {
  if (!count) return "";
  return count > 999 ? "999+" : String(count);
}

const siteScripts = [
  { id: "youtube", setting: "blocksYouTubeAds", hosts: ["youtube.com", "youtube-nocookie.com"] },
  { id: "x", setting: "blocksXAds", hosts: ["x.com", "twitter.com"] },
];

function whitelistPattern(host) {
  return /^[\d.]+$/.test(host) ? `*://${host}/*` : `*://*.${host}/*`;
}

function builtInScripts(settings, isFingerprintingOn) {
  if (!settings.isProtectionOn) return [];
  const script = (id, matches, excluded) => ({
    id,
    js: [`${id}.js`],
    matches,
    runAt: "document_start",
    world: "MAIN",
    ...(excluded.length > 0 && { excludeMatches: excluded.map(whitelistPattern) }),
  });
  return [
    ...siteScripts
      .filter(({ setting }) => settings[setting])
      .map(({ id, hosts }) => script(id, hosts.map(whitelistPattern), [...settings.whitelist, ...settings.adsAllowed])),
    ...(isFingerprintingOn ? [script("fingerprint", ["*://*/*"], [...settings.whitelist, ...(settings.serviceHosts ?? [])])] : []),
  ];
}
