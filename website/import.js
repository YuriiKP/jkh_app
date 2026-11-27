// Страница импорта: строит диплинк jkh://import?url=... из параметра.
const launch = document.getElementById('launch');
const params = new URLSearchParams(window.location.search);
const url = params.get('url');
if (url) {
  launch.href = 'jkh://import?url=' + encodeURIComponent(url);
  launch.hidden = false;
} else {
  document.getElementById('import-message').textContent = 'В ссылке не указан адрес подписки.';
}
