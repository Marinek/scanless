// Spielt die Szenen, solange sie sichtbar sind. Bei „Bewegung reduzieren“
// zeigt jede Szene ein aussagekräftiges Standbild.
(function () {
  const S = window.ScanlessScenes;
  const calm = matchMedia("(prefers-reduced-motion: reduce)");
  const narrow = matchMedia("(max-width: 820px)");
  const button = document.querySelector(".motion");
  let paused = calm.matches;

  const items = [...document.querySelectorAll("[data-scene]")].map((box) => {
    const stage = document.createElement("div");
    box.append(stage);
    const scene = S.mount(stage, box.dataset.scene);
    const item = { box, stage, scene, time: 0, visible: false };
    const fit = () => {
      const full = "full" in box.dataset && !narrow.matches;
      const [x, y, w] = full ? [0, 0, S.W] : scene.crop;
      const k = box.clientWidth / w;
      stage.style.transform = `scale(${k}) translate(${-x}px, ${-y}px)`;
    };
    new ResizeObserver(fit).observe(box);
    narrow.addEventListener("change", fit);
    fit();
    scene.seek(calm.matches ? scene.still : 0);
    return item;
  });

  const watch = new IntersectionObserver((entries) => {
    for (const e of entries) items.find((i) => i.box === e.target).visible = e.isIntersecting;
  }, { threshold: 0.25 });
  items.forEach((i) => watch.observe(i.box));

  let last = performance.now();
  function frame(now) {
    const dt = Math.min(0.1, (now - last) / 1000);
    last = now;
    if (!paused) {
      for (const i of items) {
        if (!i.visible) continue;
        i.time = (i.time + dt) % i.scene.dur;
        i.scene.seek(i.time);
      }
    }
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);

  const label = () => {
    button.textContent = paused ? "Animationen abspielen" : "Animationen anhalten";
    button.setAttribute("aria-pressed", String(paused));
  };
  button.addEventListener("click", () => { paused = !paused; label(); });
  calm.addEventListener("change", () => {
    paused = calm.matches;
    if (paused) items.forEach((i) => i.scene.seek(i.scene.still));
    label();
  });
  label();

  // Die Schnittkante des Einstiegs liegt genau auf dem Strahl.
  const hero = document.querySelector(".hero"), beam = document.querySelector(".beamline");
  const cut = () => hero.style.setProperty("--cut", beam.offsetTop - hero.offsetTop + 5 + "px");
  new ResizeObserver(cut).observe(document.querySelector(".lead"));
  document.fonts.ready.then(cut);
  cut();
})();
