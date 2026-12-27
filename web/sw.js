// Only the static workbench shell is available offline. Never cache API traffic.
const version = "rill-shell-build-14";
const assets = [
    "/",
    "/app.js",
    "/model.js",
    "/sync.js",
    "/search.js",
    "/app.css",
    "/icon.svg",
    "/manifest.webmanifest",
];
self.addEventListener("install", (event) =>
    event.waitUntil(
        caches
            .open(version)
            .then((cache) => cache.addAll(assets))
            .then(() => self.skipWaiting()),
    ),
);
self.addEventListener("activate", (event) =>
    event.waitUntil(
        (async () => {
            for (const key of await caches.keys())
                if (key.startsWith("rill-shell-") && key !== version)
                    await caches.delete(key);
            await self.clients.claim();
        })(),
    ),
);
self.addEventListener("fetch", (event) => {
    const req = event.request,
        url = new URL(req.url);
    if (
        req.method === "GET" &&
        url.origin === self.location.origin &&
        !url.search &&
        assets.includes(url.pathname) &&
        !req.headers.has("Authorization")
    ) {
        event.respondWith(
            fetch(req).catch(() =>
                caches.open(version).then((cache) => cache.match(req)),
            ),
        );
    }
});
