// GaugeView (App.swift): a 136 × 136 wheel. Track white 8%, stroke 14 with
// round caps, the used part in the angular gradient teal → violet → pink
// (which, rotated with the ring, begins at 9 o'clock), the figure in 38 bold
// monospaced and "USED" beneath. A glow in the level colour (teal / amber /
// red) at half strength, and a spring when the figure changes.

const STOPS = ["#5EEAD4", "#A78BFA", "#F472B6"];
const SIZE = 136;
const LINE = 14;
/// Room around the ring: half the line falls outside the frame, and the glow
/// (SwiftUI .shadow radius 16) reaches further still.
const PAD = LINE / 2 + 34;
const GLOW = 16;

function glow(percent: number): string {
  if (percent < 50) return "rgba(94, 234, 212, 0.5)";
  if (percent < 80) return "rgba(250, 191, 89, 0.5)";
  return "rgba(245, 89, 102, 0.5)";
}

export class Gauge {
  readonly el: HTMLElement;
  private canvas: HTMLCanvasElement;
  private number: HTMLElement;
  private shown = 0;
  private target = 0;
  private velocity = 0;
  private raf = 0;
  private last = 0;
  private scale = 1;
  private glowColour = "transparent";

  constructor() {
    this.el = document.createElement("div");
    this.el.className = "gauge";
    this.el.innerHTML = `<canvas></canvas><div class="gauge-label"><div class="gauge-num"></div><div class="gauge-used">USED</div></div>`;
    this.canvas = this.el.querySelector("canvas")!;
    this.number = this.el.querySelector(".gauge-num")!;
  }

  /** `scale`: the Size setting, so the ring stays sharp when zoomed. */
  set(percent: number, scale = 1, animate = true) {
    this.number.textContent = `${Math.round(percent)}%`;
    this.glowColour = glow(percent);
    // The number glows too: SwiftUI shadows the whole gauge.
    this.el.style.setProperty("--glow", this.glowColour);
    const rescaled = scale !== this.scale;
    this.scale = scale;
    this.target = percent;
    if (!animate || matchMedia("(prefers-reduced-motion: reduce)").matches) {
      this.shown = percent;
      this.velocity = 0;
      this.draw();
      return;
    }
    if (rescaled) this.draw();
    if (!this.raf) {
      this.last = performance.now();
      this.raf = requestAnimationFrame(this.step);
    }
  }

  /** SwiftUI .spring(response: 0.6, dampingFraction: 0.8). */
  private step = (now: number) => {
    const dt = Math.min(0.05, (now - this.last) / 1000);
    this.last = now;
    const omega = (2 * Math.PI) / 0.6;
    const k = omega * omega, c = 2 * 0.8 * omega;
    const force = -k * (this.shown - this.target) - c * this.velocity;
    this.velocity += force * dt;
    this.shown += this.velocity * dt;
    if (Math.abs(this.shown - this.target) < 0.01 && Math.abs(this.velocity) < 0.05) {
      this.shown = this.target;
      this.velocity = 0;
      this.raf = 0;
      this.draw();
      return;
    }
    this.draw();
    this.raf = requestAnimationFrame(this.step);
  };

  private draw() {
    const box = SIZE + PAD * 2;
    const dpr = (window.devicePixelRatio || 1) * this.scale;
    const px = Math.round(box * dpr);
    if (this.canvas.width !== px) {
      this.canvas.width = px;
      this.canvas.height = px;
    }
    const ctx = this.canvas.getContext("2d")!;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, box, box);
    const c = box / 2, r = SIZE / 2;
    ctx.lineWidth = LINE;
    ctx.shadowColor = this.glowColour;
    ctx.shadowBlur = GLOW * dpr;
    ctx.strokeStyle = "rgba(255,255,255,0.08)";
    ctx.beginPath();
    ctx.arc(c, c, r, 0, Math.PI * 2);
    ctx.stroke();

    const f = Math.max(0, Math.min(1, this.shown / 100));
    if (f <= 0) return;
    const grad = ctx.createConicGradient(Math.PI, c, c);
    STOPS.forEach((s, i) => grad.addColorStop(i / (STOPS.length - 1), s));
    ctx.strokeStyle = grad;
    ctx.lineCap = "round";
    ctx.beginPath();
    ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + f * Math.PI * 2);
    ctx.stroke();
  }
}
