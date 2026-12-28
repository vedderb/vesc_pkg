"""The example motor of the README, and what the package makes of it, with the functions of ui.qml as they are.

The motor is made up: its flux follows from a co-energy, as that of a real motor, but with another shape than the model
that the package fits, and the points have a little noise.
"""
import json, math, os, random, re, shutil, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ANGLES, BINS, RUNS = 7, 16, 5
TOP = 285  # The highest current that the plots reach
# The settings, about 310 and 206 A, so that the highest bins are at 300 A and 200 A
CURRENT, CURRENT_D = 300 * BINS / (BINS - 0.5), 200 * BINS / (BINS - 0.5)
LAMBDA, LQ0, LD0, POLES = 15e-3, 60e-6, 42e-6, 10
CONFIG = {"foc_motor_l": 49e-6, "foc_motor_ld_lq_diff": 16e-6, "foc_motor_flux_linkage": LAMBDA, "si_motor_poles": POLES,
          "foc_mtpa_mode": 1, "foc_current_kp": 0.049, "foc_current_ki": 10.0, "foc_motor_r": 0.01}
# The part of Lq that does not saturate, the q current and the shape of its knee, the cross saturation and that of the d axis
LEAK, IQ, KNEE, IX, ID = 6e-6, 270.0, 1.3, 625.0, 1500.0


def flux(i_d, i_q):
    """The change of the d axis flux from the magnet flux, and the q axis flux, in Wb"""
    a = 1 + i_d / IX
    psi_q = i_q * (LEAK + (LQ0 - LEAK) / (a ** KNEE + (abs(i_q) / IQ) ** KNEE) ** (1 / KNEE))
    # d psi-d / d iq = d psi-q / d id, integrated from zero
    n, h, drop = 200, abs(i_q) / 200, 0
    for k in range(n):
        x = (k + 0.5) * h
        drop += h * (LQ0 - LEAK) * x * a ** (KNEE - 1) * (a ** KNEE + (x / IQ) ** KNEE) ** (-1 / KNEE - 1) / IX
    return LD0 * i_d / (1 + i_d / ID) - drop, psi_q


def points():
    rnd = random.Random(4)
    pts, dirs = [], []
    for j in range(ANGLES):
        a = math.radians(90 * j / (ANGLES - 1))
        peak = min(CURRENT, CURRENT_D / math.sin(a)) if j else CURRENT
        dirs.append({"angle": 90 * j / (ANGLES - 1), "target": peak, "motion": 4, "swing": 0.3, "ramp": 1.5e-3, "duty": 0.6})
        for pol in range(2):
            for b in range(BINS):
                # The current of a real run is not quite the same at every angle, so the plots end one step below 300 A
                i = (b + 0.5) * peak / BINS * (-1 if pol else 1) * (1 - 3e-4 * j)
                i_d, i_q = -i * math.sin(a), i * math.cos(a)
                d, q = flux(i_d, i_q)
                pts.append({"dir": j, "pol": pol, "bin": b, "id": i_d, "iq": i_q, "psiD": d + rnd.gauss(0, 3e-5),
                            "psiQ": q + rnd.gauss(0, 3e-5), "n": RUNS})
    return pts, dirs


MAIN = """
var mMcConf = {getParamDouble: function(n) { return n in CONFIG ? CONFIG[n] : 0 }, getParamInt: function(n) { return CONFIG[n] || 0 },
    getParamEnum: function(n) { return CONFIG[n] || 0 }, hasParam: function(n) { return true }, isParamBitfield: function(n) { return true }}
var fit = null, resMeas = null, textColor = "text", plotColors = ["blue", "green", "orange", "red", "violet", "yellow", "teal", "pink"]
function run() {
    var ext = extent(), m = motor(), c = configParams(), pts = []
    points.filter(hasAllRuns).forEach(function(p) {
        if (p.id <= 0 || dirs[p.dir].angle === 0) {
            var s = p.iq < 0 ? -1 : 1
            pts.push({id: p.id, iq: s * p.iq, psiD: p.psiD, psiQ: s * p.psiQ})
        }
    })
    var job = satFitStart(pts, buildRays(1, points).filter(function(r) { return r.angle >= 0 }), m.lambda, c.lq, c.ld, false)
    while (!satFitStep(job, 1000)) {}
    fit = fitStats({i: job.result.i, lambda: job.result.lambda, p: job.result.p, useD: true,
                    lqRef: job.lq0 * job.lambda / job.i, ldRef: job.ld0 * job.lambda / job.i})
    var rays = buildRays(mtpaMinRuns), res = {tabs: [], ext: ext, lq0: c.lq, ld0: c.ld, sat: satToConfig(fit), errQ: fit.errQ, errD: fit.errD,
        curves: {}, torque: []}
    for (var t = 0; t < 9; t++) { res.tabs.push(plotData(t)) }
    ;[100, 200, TOP].forEach(function(i) {
        var best = bestAngle(rays, m, i), line = []
        for (var a = -30; a <= 40; a += 1) { line.push([a, 100 * torqueAt(rays, m, i, a) / best.torque]) }
        res.curves[i] = {line: line, best: best.angle, band: angleBand(rays, m, i, best, 0.003), fw: formulaAngle(i),
            loss: 100 * (1 - torqueAt(rays, m, i, formulaAngle(i)) / best.torque)}
    })
    for (var i = 15; i <= TOP; i += 15) { res.torque.push([i, bestAngle(rays, m, i).torque, torqueAt(rays, m, i, formulaAngle(i))]) }
    return JSON.stringify(res)
}
"""


def calculate():
    """Returns the data of the plots, in the order of the package, and a few more numbers"""
    ui = open(os.path.join(HERE, "..", "ui.qml"), encoding="utf-8").read()
    # The functions up to the drawing, and the constants between them
    code = "\n".join(re.findall(r"^    function (?:idLevels|idName)\(.*?^    }$", ui, re.M | re.S))
    body = ui[ui.index("    function motor()"):ui.index("    function niceStep(")]
    code += "\n" + "\n".join(re.findall(r"^    function \w+\(.*?^    }$", body, re.M | re.S))
    for name in ("levels", "mtpaMinRuns", "satObserver", "satMtpa", "satDecoupling", "satKp", "motionLimit"):
        code += "\nvar %s = %s" % (name, re.search(r"property \w+ %s: (.*)" % name, ui).group(1))
    pts, dirs = points()
    head = "".join("var %s = %s\n" % (n, json.dumps(v)) for n, v in (("points", pts), ("dirs", dirs), ("CONFIG", CONFIG), ("TOP", TOP)))
    qml = os.environ.get("QML") or shutil.which("qml") or "qml"
    with tempfile.TemporaryDirectory() as d:
        open(d + "/calc.js", "w", encoding="utf-8").write(head + code + MAIN)
        open(d + "/main.qml", "w").write('import QtQml\nimport "calc.js" as Calc\nQtObject { Component.onCompleted: '
                                         '{ console.log("RESULT" + Calc.run()); Qt.quit() } }\n')
        r = subprocess.run([qml, d + "/main.qml"], capture_output=True, text=True, timeout=120,
                           env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_FORCE_STDERR_LOGGING="1"))
    found = re.search(r"RESULT(\{.*\})", r.stderr + r.stdout)
    if not found:
        raise SystemExit("The functions of ui.qml did not run:\n" + r.stderr[-2000:])
    return json.loads(found.group(1))


def show(res):
    names = ["Flux Q", "Flux D", "Inductance", "MTPA Angle", "MTPA Error", "Observer", "Observer Error", "Model", "Incremental"]
    print("largest current %.1f A, d axis %.1f A, Lq0 %.1f and Ld0 %.1f µH" % (res["ext"]["iMax"], res["ext"]["dMax"], res["lq0"] * 1e6, res["ld0"] * 1e6))
    print("model", ["%.4g" % v for v in res["sat"]], "errors %.2f %% and %.2f %%" % (100 * res["errQ"], 100 * res["errD"]))
    for name, t in zip(names, res["tabs"]):
        print("\n" + name + ":", t["note"])
        for s in t["series"]:
            if s["pts"]:
                print("  %-24s" % s.get("name", "(dashed)"), " ".join("%.4g:%.4g" % tuple(p) for p in s["pts"][::max(1, len(s["pts"]) // 10)] + s["pts"][-1:]))
    for i, c in res["curves"].items():
        print(i, "A: best %.2f°, band %s, firmware %.1f°, loss %.2f %%" % (c["best"], c["band"], c["fw"], c["loss"]))
    print("torque", [["%.4g" % v for v in t] for t in res["torque"][9:]])
