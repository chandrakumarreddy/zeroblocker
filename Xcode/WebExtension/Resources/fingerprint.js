(() => {
  const seed = crypto.getRandomValues(new Uint32Array(1))[0];
  const noise = (index) => {
    let value = Math.imul(index ^ seed, 0x9e3779b1);
    value = Math.imul(value ^ (value >>> 15), 0x85ebca6b);
    return (value ^ (value >>> 13)) >>> 0;
  };

  const wrap = (owner, name, apply) => {
    const original = owner?.[name];
    if (typeof original === "function") owner[name] = new Proxy(original, { apply });
  };

  const { getContext } = HTMLCanvasElement.prototype;
  const { drawImage, getImageData, putImageData } = CanvasRenderingContext2D.prototype;
  if (/^function\s*\(/.test(Function.prototype.toString.call(getImageData))) return;

  const alterPixels = (image, left = 0, top = 0) => {
    const { data, width } = image;
    for (let index = 0; index < data.length; index += 4) {
      if (data[index + 3] === 0) continue;
      const pixel = index / 4;
      const value = noise((top + Math.floor(pixel / width)) * 65536 + left + (pixel % width));
      if (value % 16 === 0) data[index + ((value >>> 4) % 3)] ^= 1;
    }
    return image;
  };

  const alteredCopy = (canvas) => {
    try {
      const { width, height } = canvas;
      if (!width || !height) return canvas;
      const copy = document.createElement("canvas");
      copy.width = width;
      copy.height = height;
      const context = Reflect.apply(getContext, copy, ["2d"]);
      Reflect.apply(drawImage, context, [canvas, 0, 0]);
      const image = Reflect.apply(getImageData, context, [0, 0, width, height]);
      Reflect.apply(putImageData, context, [alterPixels(image), 0, 0]);
      return copy;
    } catch {
      return canvas;
    }
  };

  for (const name of ["toDataURL", "toBlob"]) {
    wrap(HTMLCanvasElement.prototype, name, (target, canvas, values) => {
      const copy = canvas instanceof HTMLCanvasElement ? alteredCopy(canvas) : canvas;
      const result = Reflect.apply(target, copy, values);
      if (copy !== canvas) copy.width = 0;
      return result;
    });
  }

  wrap(CanvasRenderingContext2D.prototype, "getImageData", (target, context, values) =>
    alterPixels(Reflect.apply(target, context, values), Number(values[0]) || 0, Number(values[1]) || 0),
  );

  const alterSamples = (samples, offset = 0) => {
    for (let index = 0; index < samples.length; index += 1) {
      const value = noise(index + offset);
      if (samples[index] !== 0 && value % 8 === 0) samples[index] *= 1 + ((value >>> 8) % 100) * 1e-8 + 1e-7;
    }
  };

  const alteredChannels = new WeakMap();
  wrap(globalThis.AudioBuffer?.prototype, "getChannelData", (target, buffer, values) => {
    const samples = Reflect.apply(target, buffer, values);
    const channels = alteredChannels.get(buffer) ?? new Set();
    alteredChannels.set(buffer, channels);
    const channel = Number(values[0]);
    if (!channels.has(channel) && samples.some((sample) => sample !== 0)) {
      channels.add(channel);
      alterSamples(samples);
    }
    return samples;
  });

  wrap(globalThis.AudioBuffer?.prototype, "copyFromChannel", (target, buffer, values) => {
    const result = Reflect.apply(target, buffer, values);
    if (!alteredChannels.get(buffer)?.has(Number(values[1]))) alterSamples(values[0], Number(values[2]) || 0);
    return result;
  });

  wrap(globalThis.AnalyserNode?.prototype, "getFloatFrequencyData", (target, node, values) => {
    const result = Reflect.apply(target, node, values);
    alterSamples(values[0]);
    return result;
  });
})();
