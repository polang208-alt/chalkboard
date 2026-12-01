// VTracer WASM 加载胶水：把 wasm-pack web 产物挂到 window 上供 Dart 调用。
import init, { vectorize } from './vtracer/vtracer_web.js';

let readyPromise = null;
function ensureReady() {
  if (!readyPromise) readyPromise = init();
  return readyPromise;
}

window.vtracerVectorize = async function (rgba, w, h, params) {
  await ensureReady();
  const arr = rgba instanceof Uint8Array ? rgba : new Uint8Array(rgba);
  return vectorize(arr, w, h, params);
};

window.vtracerReady = async function () {
  try {
    await ensureReady();
    return true;
  } catch (e) {
    console.warn('vtracer init failed:', e);
    return false;
  }
};
