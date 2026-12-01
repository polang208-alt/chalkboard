// VTracer WASM 加载胶水：wasm 引擎 + 原生文件选择，挂 window 供 Dart 调用。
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

// 原生文件选择（不经 dart:html，兼容性最大化）。返回 Uint8Array 或 null（取消）。
window.pickImageFile = function () {
  return new Promise((resolve) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.style.display = 'none';
    document.body.appendChild(input);
    let done = false;
    const finish = (v) => {
      if (done) return;
      done = true;
      input.remove();
      resolve(v);
    };
    input.addEventListener('change', () => {
      const f = input.files && input.files[0];
      if (!f) { finish(null); return; }
      console.log('[trace] 已选文件:', f.name, f.type, f.size + 'B');
      const reader = new FileReader();
      reader.onload = () => {
        try { finish(new Uint8Array(reader.result)); }
        catch (e) { console.warn('[trace] 读文件失败', e); finish(null); }
      };
      reader.onerror = () => finish(null);
      reader.readAsArrayBuffer(f);
    });
    // 取消（无 change 事件）时兜底：聚焦回来且 5 分钟仍无结果则视为取消
    window.addEventListener('focus', function onFocus() {
      window.removeEventListener('focus', onFocus);
      setTimeout(() => { if (!done && !input.files.length) finish(null); }, 800);
    });
    input.click();
  });
};
