const switches = [...document.querySelectorAll("#demo input")];
const parts = [...document.querySelectorAll("#demo [data-kind]")];

function drawDemo() {
  const on = switches.filter((input) => input.checked);
  const names = on.map((input) => input.name);
  const total = on.reduce((sum, input) => sum + Number(input.dataset.items), 0);
  for (const part of parts) part.classList.toggle("off", names.includes(part.dataset.kind));
  document.querySelector("#blocked").textContent = `Blocked on this page: ${total}`;
}

for (const input of switches) input.addEventListener("change", drawDemo);
drawDemo();

const answers = [...document.querySelectorAll("[data-block]")];

for (const answer of answers) {
  answer.addEventListener("click", () => {
    for (const other of answers) other.setAttribute("aria-pressed", String(other === answer));
    const isBlocking = answer.dataset.block === "yes";
    document.querySelector("#count").textContent = isBlocking
      ? "Blocked on this page: 5"
      : "ZeroBlocker is off on this site";
    document.querySelector("#list").hidden = !isBlocking;
  });
}

const copy = document.querySelector("#copy");

copy.addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(document.querySelector("#commands").textContent);
    copy.textContent = "Copied";
  } catch {
    getSelection().selectAllChildren(document.querySelector("#commands"));
    copy.textContent = "Selected";
  }
  setTimeout(() => { copy.textContent = "Copy"; }, 2000);
});
