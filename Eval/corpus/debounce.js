// Wait until the user stops typing before firing the handler.
function debounce(handler, delayMs) {
  let timer;
  return (...args) => {
    clearTimeout(timer);
    timer = setTimeout(() => handler(...args), delayMs);
  };
}
