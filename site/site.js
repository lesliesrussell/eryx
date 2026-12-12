"use strict";

const output = document.querySelector("#demo-output");
const steps = document.querySelectorAll("[data-step]");
const messages = [
  "Ready to evaluate greeting.ss.",
  "M-x eval-buffer → Command registered: greet",
  "M-x greet → Hello from Eryx."
];

steps.forEach(button => {
  button.addEventListener("click", () => {
    steps.forEach(step => step.setAttribute("aria-pressed", String(step === button)));
    output.textContent = messages[Number(button.dataset.step)];
  });
});

const copy = document.querySelector("[data-copy]");
if (navigator.clipboard && window.isSecureContext) {
  copy.hidden = false;
  copy.addEventListener("click", async () => {
    const code = document.getElementById(copy.dataset.copy);
    const status = document.querySelector("#copy-status");
    try {
      await navigator.clipboard.writeText(code.textContent);
      copy.textContent = "Copied";
      status.textContent = "Command copied.";
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      const selection = getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      status.textContent = "Command selected. Use your copy shortcut.";
    }
  });
}
