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
const visible = new Set();
let isMoving = !matchMedia("(prefers-reduced-motion: reduce)").matches;

function drawMotion() {
  motion.textContent = isMoving ? "Pause motion" : "Play motion";
  for (const video of videos) {
    if (isMoving && visible.has(video)) video.play().catch(() => {});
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

function drawProgress() {
  const root = document.documentElement;
  const length = root.scrollHeight - innerHeight;
  one(".progress").style.scale = `${length > 0 ? Math.min(1, scrollY / length) : 0} 1`;
}

addEventListener("scroll", drawProgress, { passive: true });
addEventListener("resize", drawProgress);
drawProgress();

const copy = one("#copy");

copy.addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(one("#commands").textContent);
    copy.textContent = "Copied";
  } catch {
    getSelection().selectAllChildren(one("#commands"));
    copy.textContent = "Selected";
  }
  setTimeout(() => { copy.textContent = "Copy"; }, 2000);
});
