// Fades each block in as it scrolls into view. Without IntersectionObserver everything is simply shown.
(function () {
  var blocks = document.querySelectorAll('.reveal');
  if (!('IntersectionObserver' in window)) {
    blocks.forEach(function (el) { el.classList.add('in'); });
    return;
  }
  var observer = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      if (!entry.isIntersecting) return;
      entry.target.classList.add('in');
      observer.unobserve(entry.target);
    });
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
  blocks.forEach(function (el) { observer.observe(el); });
})();

// Opens the demo video in a lightbox. Without <dialog> support the link simply goes to the video file.
(function () {
  var link = document.querySelector('[data-demo]');
  var box = document.querySelector('.lightbox');
  if (!link || !box || typeof box.showModal !== 'function') return;
  var video = box.querySelector('video');
  link.addEventListener('click', function (e) {
    e.preventDefault();
    box.showModal();
    video.currentTime = 0;
    video.play().catch(function () {});
  });
  box.querySelector('.lightbox-close').addEventListener('click', function () { box.close(); });
  // A click on the dimmed backdrop lands on the dialog itself, outside the video.
  box.addEventListener('click', function (e) { if (e.target === box) box.close(); });
  box.addEventListener('close', function () { video.pause(); });
})();
