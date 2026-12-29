const all = (selector) => [...document.querySelectorAll(selector)];
const one = (selector) => document.querySelector(selector);

const agent = navigator.userAgent;
const isAndroid = /Android/.test(agent);
const isApple = /iPhone|iPad|iPod/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1);
const device = isAndroid ? ["phone", "android"] : isApple ? ["phone", "apple"] : ["mac"];

for (const part of all("[data-on]")) {
  part.hidden = !part.dataset.on.split(" ").some((name) => device.includes(name));
}

const told = one("#told");
let toldTimer;

function tell(message, delay) {
  told.textContent = message;
  clearTimeout(toldTimer);
  toldTimer = setTimeout(() => { told.textContent = ""; }, delay);
}

async function copyLink(url) {
  try {
    await navigator.clipboard.writeText(url);
    tell("Link copied. Open it on your Mac.", 4000);
  } catch {
    tell(url, 20000);
  }
}

async function sendLink(url) {
  if (!navigator.share) return copyLink(url);
  try {
    await navigator.share({ title: "ZeroBlocker for Mac", url });
  } catch (error) {
    if (error.name !== "AbortError") await copyLink(url);
  }
}

for (const button of all("[data-link]")) {
  const act = button.dataset.link === "copy" ? copyLink : sendLink;
  button.addEventListener("click", () => act(new URL("/#install", location.href).href));
}

const switches = all(".controls input");
const junk = all(".junk");

function drawDemo() {
  const on = switches.filter((input) => input.checked);
  const names = on.map((input) => input.name);
  for (const part of junk) part.classList.toggle("gone", names.includes(part.dataset.kind));
  one("#blocked b").textContent = on.reduce((sum, input) => sum + Number(input.dataset.items), 0);
}

for (const input of switches) input.addEventListener("change", drawDemo);
drawDemo();

const tabs = all(".tabs button");

for (const tab of tabs) {
  tab.addEventListener("click", () => {
    for (const other of tabs) other.setAttribute("aria-pressed", String(other === tab));
    for (const shot of all(".shots img")) shot.hidden = shot.dataset.shot !== tab.dataset.shot;
  });
}

const videos = all("video");
const motion = one("#motion");
const sound = one("#sound");
const hero = one(".hero video");
const visible = new Set();
let isMoving = !matchMedia("(prefers-reduced-motion: reduce)").matches;
const blocked = new Set();
const images = new Map();

function start(video) {
  video.play().catch((error) => {
    if (error.name !== "NotAllowedError") return;
    if (video.muted) blocked.add(video);
    video.muted = true;
    drawMotion();
  });
}

function showImage(video, isShown) {
  video.hidden = isShown;
  if (isShown === images.has(video)) return;
  if (!isShown) {
    images.get(video).remove();
    images.delete(video);
    return;
  }
  const image = new Image();
  image.className = "moving";
  image.alt = video.ariaLabel;
  image.src = video.querySelector("source:last-child").src;
  images.set(video, image);
  video.after(image);
}

function unlock() {
  if (!blocked.size) return;
  blocked.clear();
  drawMotion();
}

function drawMotion() {
  motion.ariaLabel = isMoving ? "Pause motion" : "Play motion";
  motion.classList.toggle("is-paused", !isMoving);
  sound.ariaLabel = hero.muted ? "Turn sound on" : "Turn sound off";
  sound.classList.toggle("is-on", !hero.muted);
  for (const video of videos) {
    const isActive = isMoving && visible.has(video.parentElement);
    showImage(video, isActive && blocked.has(video));
    if (isActive && !blocked.has(video)) start(video);
    else video.pause();
  }
}

const watcher = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    if (isIntersecting) visible.add(target);
    else visible.delete(target);
  }
  drawMotion();
});

for (const video of videos) watcher.observe(video.parentElement);
motion.hidden = false;
motion.addEventListener("click", () => {
  isMoving = !isMoving;
  drawMotion();
});
addEventListener("click", unlock);

sound.hidden = false;
sound.addEventListener("click", () => {
  hero.muted = !hero.muted;
  if (!hero.muted) isMoving = true;
  drawMotion();
});

const progress = one(".progress");
const panels = all(".panel");
let isDrawing = false;

function drawScroll() {
  isDrawing = false;
  const length = document.documentElement.scrollHeight - innerHeight;
  const tops = panels.map((panel) => panel.getBoundingClientRect().top);
  const gap = Number.parseFloat(getComputedStyle(panels[0]).top) || 0;
  progress.style.scale = `${length > 0 ? Math.min(1, scrollY / length) : 0} 1`;
  panels.forEach((panel, index) => panel.classList.toggle("covered", tops[index + 1] <= gap + 0.5));
}

function planScroll() {
  if (isDrawing) return;
  isDrawing = true;
  requestAnimationFrame(drawScroll);
}

addEventListener("scroll", planScroll, { passive: true });
addEventListener("resize", planScroll);
drawScroll();
