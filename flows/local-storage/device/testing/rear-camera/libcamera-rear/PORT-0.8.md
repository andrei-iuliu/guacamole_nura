# libcamera-rear: port from 0.7.2-r2 to 0.8.0-r0

libcamera 0.8.0 renamed the software ISP's IPA from `simple` to `softisp`
(`src/ipa/softisp`, `softisp.mojom`, namespace `ipa::softisp`,
`-Dipas=softisp`, tuning files in `share/libcamera/ipa/softisp`). Exposure and
white balance are now the libipa algorithms (`AgcMeanLuminance`, because our
sensors have helpers, and grey-world `AwbAlgorithm`), and lens shading is a
17x17 grid (`Lsc`). The port follows three rules:

1. Use an upstream 0.8 feature configured in the tuning file wherever it
   behaves close to what our patch did.
2. Keep each remaining patch small and single-purpose. Prefer new files and
   algorithms to edits of upstream files.
3. Keep 0.7.2 behaviour wherever the user would notice a difference. Where it
   could not be kept exactly, see "Questions for the user".

The series applies to a clean 0.8.0 tarball in `source=` order with no fuzz
and no offsets. The cross build (`scripts/nura_container.sh camera-lib`)
reports no compiler warnings at all, the same as plain upstream 0.8.0. Every
modified shader (`bayer_1x_packed.frag` and `bayer_unpacked.frag` for RAW10P
and RAW12P, with and without `APPLY_LSC`, plus `postfilter.frag`) compiles
with Mesa's GLSL ES 1.00 compiler. None of this has been run on the phone yet.

The upstream column:

- **upstreamable**: could be sent to libcamera.
- **tuning-only**: now just tuning-file content.
- **local-only**: specific to this phone or to our taste.

## Decision table

| Patch | Decision | Why | What replaces it / what changed | Upstream | What upstreaming would need |
|---|---|---|---|---|---|
| 0002 simple: skip hwISP formats if swISP is active | applies as is | unchanged code | — | upstreamable | It is Robert Mader's patch; it needs a pipeline-level option, since some boards want both format sets. |
| 0003 S5K3M5 sensor data | applies as is | sensor data | — | upstreamable | Test-pattern modes and a gain model checked against the datasheet. |
| 0004 IMX586 sensor data | applies as is | sensor data | — | upstreamable | Same as 0003. |
| 0005 contrast autofocus | ported | core feature; the IPA moved | Same algorithm in `src/ipa/softisp/algorithms/af.cpp`: `std::span` instead of the removed `Span`, `activeArea.size()`, and sharpness accumulated inside 0.8's statistics macros. The lens list goes through `softisp.mojom` as before. | local-only for now | The libipa AF framework (rkisp1/ipu3 share none yet), a lens control path in the simple pipeline, and a sharpness statistic in `SwIspStats`. |
| 0006 IMX481 sensor data | applies as is | sensor data | — | upstreamable | Same as 0003. |
| 0008 responsive 3A and AF windows | ported | AF grid and per-frame statistics still needed | 0.8 already sets `ScalerCropMaximum` from the analogue crop, and its AGC hunk is gone with the libipa AGC. What is left: the 5x5 AF sharpness grid and statistics every frame (`kStatPerNumFrames = 1`). | local-only | Comes with AF (0005). |
| 0009 preserve requested AGC state | dropped | upstream 0.8 | libipa AGC: `ExposureTimeMode`/`AnalogueGainMode`, its own manual/auto state and gain quantisation. | — | — |
| 0010 tighten automatic controls | ported (AF part only) | the AGC/AWB parts are upstream behaviour now | libipa's AGC runs every frame from each frame's own exposure and gain, so no shorter interval is needed. AWB smoothing is libipa's 0.2 a frame (ours was 0.25). The AF monitor delay is kept. | local-only | Comes with AF. |
| 0011 dma-buf allocator falls back to the system heap | applies as is | unchanged code | — | upstreamable | Generic: CMA too small for a full-resolution frame. Needs a review of the fallback policy. |
| 0012 GPU statistics over the visible input | applies as is | 0.8 still uses an output-sized window at the origin | — | upstreamable | A genuine bug fix for the GPU debayer's statistics window. |
| 0013 let the lens settle before AF samples | ported (paths only) | AF | — | local-only | Comes with AF. |
| 0014 contrast/saturation defaults from tuning | applies as is | 0.8's Adjust still ignores its tuning | — | upstreamable | Small and generic. |
| 0015 keep exposure and white balance across configurations | ported as the new **KeepState** algorithm | leaves the libipa AGC/AWB untouched | `algorithms/keep_state.cpp`, listed after Agc and Awb. It saves their automatic state after each frame with statistics. Its `configure()`, which runs after theirs, restores that state when the line duration and the exposure/gain limits are unchanged. | upstreamable | Better done inside libipa `AgcAlgorithm`/`AwbAlgorithm::configure()` for every IPA. |
| 0016 fit the AF peak between fine samples | ported (paths only) | AF | — | local-only | Comes with AF. |
| 0017 keep focus across configurations | ported | AF | The Af algorithm keeps its own copy of the focus state and restores it in `configure()` when the focus range is the same. The 0.7.2 version kept it in the IPA context instead. | local-only | Comes with AF. |
| 0018 highlights: exposure headroom and digital gain | ported as the new **Headroom** algorithm | keeps the AGC upstream | `algorithms/headroom.cpp`, listed after Agc. It takes the headroom off the exposure that Agc prepared, analogue gain first, and sets the digital gain (shader shoulder, CPU gamma table). The only edit to upstream `agc.cpp`: it judges the histogram scaled by that digital gain. Step: 0.125 stop per frame, where 0.7.2 took 0.25 every second frame (same rate). | local-only | libipa would want this as an AGC feature (HDR-like headroom) with a defined digital-gain stage in `DebayerParams`. |
| 0019 highlights clipped in every channel render white | applies as is (shaders) | unchanged | — | upstreamable | Small shader change; needs agreement on the highlight look. |
| 0020 steadier continuous AF | ported (paths only) | AF | — | local-only | Comes with AF. |
| 0021 start AF scans on settled exposure | ported | AF; libipa's AGC keeps no convergence counters | Af now calls exposure settled when the AGC's automatic exposure times gain has held within 3% for 3 frames (at most 20 frames of waiting, as before). | local-only | Comes with AF. A libipa "AE converged" state (AeState) would replace this. |
| 0022 validate AF controls | ported (paths only) | AF | — | local-only | Comes with AF. |
| 0023 exposure target from tuning | dropped | upstream 0.8 | Tuning: `relativeLuminanceTarget`. IMX586 0.23 (the 0.7.2 MSV 1.7); IMX481, S5K3M5 and IMX471 0.40 (the 0.7.2 default MSV 2.5). The values come from simulating the MSV loop's equilibrium on log-normal scenes. | tuning-only | — |
| 0024 manual exposure and gain controls | mostly dropped → upstream; AeState kept as a new **AeState** algorithm | libipa's AGC publishes the controls but not `AeState`, which apps read to wait for exposure to settle | The controls come from upstream: `ExposureTimeMode`, `AnalogueGainMode`, `ExposureTime`, `AnalogueGain`, `ExposureValue`, `AeConstraintMode`, `AeExposureMode`, `FrameDurationLimits`. `algorithms/ae_state.cpp`, listed after Agc, reports idle when both exposure and gain are manual, converged when exposure × gain has held within 1% for 3 frames, and searching otherwise. | upstreamable | `AeState` belongs in libipa `AgcAlgorithm`, from the AGC filter's own convergence. |
| 0025 leave clipped pixels out of white balance | dropped | upstream 0.8 | 0.8's statistics sum only pixels with every channel under 95% of full scale. | — | — |
| 0026 radial lens shading correction | dropped → tuning + 0031 | upstream 0.8 has grid LSC | `lsc_table.py` turns the radial fit into a 17x17 `Lsc` `type: table` grid (IMX586). With 0031 the GPU result follows the radial fit within 1.7% everywhere (median 0.8%, quantisation included); without 0031 the corners were up to 10% off. | tuning-only (plus 0031) | — |
| 0027 lens shading applied to the statistics | ported | 0.8 applies LSC in the shaders only, so AE/AWB would see the dark raw corners | `SwStatsCpu::setLensShading(DebayerParams)` samples the `lscLut` grid per 16x16 block the way the shaders do. Only the GPU debayer calls it, as only it applies LSC. A check per sample replaces 0.7.2's template variants, so fewer upstream lines change. | upstreamable | A real gap in upstream: statistics should see the shading the output gets. Needs benchmarking on a slow CPU. |
| 0028 highlight-priority AE | mostly dropped → tuning; small patch kept | upstream `AeConstraintMode` covers the core | IMX586 tuning: `AeConstraintMode: Normal: upper {qLo 0.98, qHi 1.0, yTarget 0.75}`. The patch now only adds `maxHighlightEv` (2.5 stops, as 0.7.2): an extra lower bound applied after the mode's bounds, so the frame never goes more than 2.5 stops under the target. | upstreamable (the limit) | A generic "maximum constraint depth" option in `AgcMeanLuminance`. |
| 0029 noise reduction and sharpening | ported | no upstream equivalent | Detail algorithm and second GPU pass unchanged in function. The gain it follows is now the frame's analogue gain times Headroom's digital gain. The intermediate texture uses unit 3 (the LSC grid has unit 2). `glUseProgram()` replaces a helper that 0.8's eGL lacks. | local-only | Upstream would want a generic post-processing stage in the GPU debayer. The filter itself comes from Omarchy Mobile (LGPL). |
| 0030 camera names by role | ported (applies at the new place) | unchanged | — | local-only | Device-specific; upstream would want this from the device tree or a configuration file. |
| 0031 (new) sample the LSC grid at its nodes | new | upstream bug: nodes computed at i/16, but the texture is read at texel centres (i+0.5)/17 | Maps the frame position onto the texel centres in both Bayer shaders. | upstreamable | Pass the grid size from C++ (`kLscGridSize`) instead of the constant 17. |
| 0032 (new) EGL: keep the DMA-BUF image alive | ported from the 0.7.2 recipe's `0031-libcamera-egl-keep-image-alive.patch` | the bug is still in 0.8.0: `egl.cpp` destroys the EGLImage right after binding it, and the per-fd caches are sized exactly `bufferCount`, so about every fourth frame came out near-black | The `eGLImage` owns the image and releases it in its destructor through the `eglDestroyImageKHR` pointer from eGL's function table, which it stores with the display. A re-import releases the image it replaces. The caches get 4 spare slots. | upstreamable | A genuine upstream bug fix; upstream may prefer an RAII wrapper for the EGLImage. |

The decision on lens shading: **tuning-only**, plus the small shader fix 0031.
The upstream grid reproduces our radial model as closely as the 0.7.2 float
path did, apart from 8-bit quantisation of the gains (under 1%). So porting
0026's own shader code would add nothing. Patch 0027 is still needed, because
upstream leaves the statistics uncorrected.

Every behaviour that 0.7.2 applied to all cameras is now tuning content.
Headroom, AeState and KeepState are listed in all four tuning files. `imx471.yaml` (new)
keeps the front camera on the 0.7.2 exposure: 0.8 has an IMX471 sensor helper,
so without its own file the front camera would use libipa's defaults (target
0.16 plus a lower bound on the top 2%), about a stop darker.

## Behaviour that changed

These are expected to be close to 0.7.2, but they are not identical:

- **Exposure loop.** The libipa mean-luminance AGC replaces the MSV loop. The
  targets are a mapping from MSV, not a measurement, so overall brightness can
  differ slightly by scene. Convergence speed: 0.2 a frame near the target, and
  full speed for the first 10 frames.
- **AGC constraints.** libipa adds "top 2% at least half scale" when a tuning
  file has no constraint. Every tuning file now defines an empty bound to keep
  0.7.2's behaviour (no such constraint).
- **Highlight priority (IMX586).** 0.7.2 modelled the output chain (AWB gains,
  shoulder, contrast, gamma) and kept at most 2% of the output at or above
  250/255. 0.8 keeps the top 2% of the raw luma under 0.75. That is about
  where a neutral highlight renders near white, but the two rules are not the
  same. The 0.7.2 hysteresis (0.25 stop down, 0.1 up) is gone: the AGC's own
  filter smooths it.
- **Manual exposure controls.** `ExposureValue` ranges over ±8 (was ±2).
  `AeState` is still reported (AeState algorithm), but "converged" now means
  exposure × gain held within 1% for 3 frames. In 0.7.2 it meant 3 frames in
  which the MSV loop made no change. `DigitalGain` is still published
  (Headroom).
- **White balance.** libipa grey world, smoothing 0.2 a frame (was 0.25). With
  no unsaturated pixels at all it reports invalid statistics; 0.7.2 fell back
  to all pixels below 2%.
- **Autofocus start.** The "exposure settled" test is now 3% stability over
  3 frames (0.7.2 used the AGC's own convergence count).
- **Lens shading.** Within 1.7% of the radial fit, from 8-bit grid gains. The
  CPU debayer (used only when EGL is unavailable) applies no lens shading in
  0.8; in 0.7.2 it did.

## Questions for the user

1. **Highlight constraint depth.** The 0.75 raw-luma limit for the IMX586 is
   derived, not measured. It needs the window A/B from 2026-11-21 repeated (0.7.2:
   clipped 14% → 3.4%). If the room comes out darker or the window clips more,
   tune `yTarget` (0.70–0.85) or `maxHighlightEv`. The 2.5-stop limit was kept
   as the option closest to 0.7.2.
2. **Exposure targets.** 0.23 (IMX586) and 0.40 (the others) reproduce the 0.7.2
   MSV targets on simulated scenes. Compare luma on the phone (0.7.2 A/B: MSV 1.7
   gave luma 109) and adjust `relativeLuminanceTarget` if needed.
3. **The upstream default lower bound (top 2% ≥ 0.5).** It is disabled to match
   0.7.2. It would brighten low-key scenes. Keep it disabled?
4. **CPU-debayer fallback has no lens shading.** Upstream 0.8 applies LSC on the
   GPU only. This only matters if EGL fails on the phone. Porting a CPU path
   would mean a larger patch to `debayer_cpu.cpp`; not done.
5. **Same soname as the system libcamera** (resolved). The private library
   is `libcamera.so.0.8`, like Nura's system libcamera. The recipe sets
   `sonameprefix="libcamera-rear:"`, so the apk provides
   `so:libcamera-rear:libcamera.so.0.8` and can never satisfy PipeWire's
   `so:libcamera.so.0.8`. Run `/opt/nura-rear-camera/bin/cam` through
   `cam-rear`: without its `LD_LIBRARY_PATH` it loads the system library.
6. **0008's author.** The 0.7.2 file had no header. It now carries the default
   `From: andrei-iuliu`; correct it if it came from elsewhere.
