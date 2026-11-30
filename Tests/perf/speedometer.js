// Speedometer's result once it has one, else "": the score, its ± and every
// metric's mean (ms), as Speedometer's own details table lists them.
(() => {
  const c = globalThis.benchmarkClient;
  if (!c || !c._hasResults) return "";
  const means = {};
  for (const m of Object.values(c._metrics))
    if (!m.name.startsWith("Iteration-")) means[m.name] = +m.mean.toFixed(2);
  return JSON.stringify({
    score: document.getElementById("result-number").textContent,
    delta: document.getElementById("confidence-number").textContent,
    means,
  });
})()
