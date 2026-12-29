const all = (selector) => [...document.querySelectorAll(selector)];
const one = (selector) => document.querySelector(selector);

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

function start(video) {
  video.play().catch((error) => {
    if (error.name !== "NotAllowedError" || video.muted) return;
    video.muted = true;
    drawMotion();
  });
}

function drawMotion() {
  motion.ariaLabel = isMoving ? "Pause motion" : "Play motion";
  motion.classList.toggle("is-paused", !isMoving);
  sound.ariaLabel = hero.muted ? "Turn sound on" : "Turn sound off";
  sound.classList.toggle("is-on", !hero.muted);
  for (const video of videos) {
    if (isMoving && visible.has(video)) start(video);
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

for (const video of videos) watcher.observe(video);
motion.hidden = false;
motion.addEventListener("click", () => {
  isMoving = !isMoving;
  drawMotion();
});

sound.hidden = false;
sound.addEventListener("click", () => {
  hero.muted = !hero.muted;
  if (!hero.muted) isMoving = true;
  drawMotion();
});

function drawProgress() {
  const root = document.documentElement;
  const length = root.scrollHeight - innerHeight;
  one(".progress").style.scale = `${length > 0 ? Math.min(1, scrollY / length) : 0} 1`;
}

addEventListener("scroll", drawProgress, { passive: true });
addEventListener("resize", drawProgress);
drawProgress();
