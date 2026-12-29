import assert from "node:assert/strict";
import { test } from "node:test";
import { page, read } from "./support.mjs";

test("audio and canvas readback change slightly and stay the same when read again", () => {
  class AudioBuffer {
    constructor(samples) {
      this.samples = Float32Array.from(samples);
    }
    getChannelData() {
      return this.samples;
    }
  }
  class CanvasRenderingContext2D {
    drawImage() {}
    putImageData() {}
    getImageData(left, top, width, height) {
      return { width, height, data: new Uint8ClampedArray(width * height * 4).fill(100) };
    }
  }
  class HTMLCanvasElement {
    getContext() {}
  }
  const { run } = page({ AudioBuffer, CanvasRenderingContext2D, HTMLCanvasElement, crypto });
  run(read("fingerprint.js"));
  const original = new Array(4000).fill(0.5);
  const buffer = new AudioBuffer(original);
  const first = [...buffer.getChannelData(0)];
  assert.notDeepEqual(first, original);
  assert.ok(first.every((value) => Math.abs(value - 0.5) < 1e-5));
  assert.deepEqual([...buffer.getChannelData(0)], first);
  const context = new CanvasRenderingContext2D();
  const pixels = [...context.getImageData(0, 0, 40, 40).data];
  assert.ok(pixels.some((value) => value !== 100));
  assert.ok(pixels.every((value) => Math.abs(value - 100) <= 1));
  assert.deepEqual([...context.getImageData(0, 0, 40, 40).data], pixels);
});

test("a second run on the same page adds no more noise", () => {
  class CanvasRenderingContext2D {
    drawImage() {}
    putImageData() {}
    getImageData(left, top, width, height) {
      return { width, height, data: new Uint8ClampedArray(width * height * 4).fill(100) };
    }
  }
  class HTMLCanvasElement {
    getContext() {}
  }
  const { run } = page({ CanvasRenderingContext2D, HTMLCanvasElement, crypto });
  run(read("fingerprint.js"));
  run(read("fingerprint.js"));
  const { data } = new CanvasRenderingContext2D().getImageData(0, 0, 100, 100);
  const changed = data.filter((value) => value !== 100).length;
  assert.ok(changed > 300 && changed < 900, `${changed} values changed`);
});
