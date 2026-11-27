try {
  const response = await fetch('/api/latest.json', { signal: AbortSignal.timeout(4000) });
  if (response.ok) {
    const { payload } = await response.json();
    const { version } = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(payload), (c) => c.charCodeAt(0))));
    if (/^\d+\.\d+\.\d+$/.test(version)) {
      const latest = document.querySelector('#latest');
      latest.textContent = 'Версия ' + version;
      latest.hidden = false;
    }
  }
} catch { /* ссылки на скачивание работают независимо */ }
