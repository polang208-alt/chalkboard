// VTracer WASM 加载胶水：wasm 引擎挂 window 供 Dart 调用。
// （文件选择已改用 image_picker 插件，不再需要原生 input 胶水。）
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
