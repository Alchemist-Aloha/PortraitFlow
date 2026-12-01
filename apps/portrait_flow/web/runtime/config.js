// Resolve both the WASM binary and its ES module against this deployment.
ort.env.wasm.wasmPaths = new URL('.', document.currentScript.src).href;
ort.env.wasm.numThreads = 1;
ort.env.wasm.proxy = true;

// The release build emits this manifest; development builds run without a cache.
if ('serviceWorker' in navigator && crypto.subtle) {
  fetch(new URL('precache_manifest.json', document.baseURI), {cache: 'no-store'})
    .then(async response => {
      if (!response.ok) return;
      const manifest = await response.text();
      if (!manifest.startsWith('{')) return;
      const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(manifest));
      const version = [...new Uint8Array(hash)].map(byte => byte.toString(16).padStart(2, '0')).join('');
      await navigator.serviceWorker.register(new URL(`offline.js?v=${version}`, document.baseURI));
    })
    .catch(() => {}); // An offline reopen is already controlled by the installed worker.
}
