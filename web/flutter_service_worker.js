// 自杀式 service worker：顶替历史 PWA 缓存版。
// 任何页面注册它 → 立即注销自己 + 清空全部缓存。
// 仅当确实清除过旧缓存（= 用户曾被困于旧 SW 的缓存版）才刷新页面，
// 避免误刷新正在书写/描摹中的用户（会丢未持久化的笔画）。
// 配合 index.html 的 getRegistrations 注销脚本与 --pwa-strategy=none，
// 保证用户永远不会被陈旧缓存困在旧构建里。
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    const hadStaleCache = keys.length > 0; // 自毁 SW 自己不写缓存，>0 必来自旧版
    await Promise.all(keys.map((k) => caches.delete(k)));
    await self.registration.unregister();
    if (hadStaleCache) {
      const clients = await self.clients.matchAll({ type: 'window' });
      for (const c of clients) {
        if (c.navigate) c.navigate(c.url);
      }
    }
  })());
});
