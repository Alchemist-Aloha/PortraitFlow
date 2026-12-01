# Passport Studio: Cross-Platform Flutter Technical Specification

Passport Studio is an offline-first, cross-platform Flutter application for capturing, aligning, matting, and printing biometric passport and visa photographs across Android, iOS, macOS, Windows, Linux, and Web. Every image operation runs locally on the device. No user photo leaves the machine, which eliminates server inference costs and solves the core privacy objection people have with online ID photo tools.

The Flutter app uses a Dart pub workspace targeting Flutter 3.44+ and Dart 3.12+, with Swift Package Manager as the default Apple dependency mechanism. The app resolves its three standalone packages from pub.dev.

---

## 1. System Architecture and Workspace Layout

The project separates UI orchestration from compute-heavy imaging and inference work. Pixel manipulation and tensor preparation never execute on the main UI isolate; they run inside background Dart isolates, while neural network execution runs in native ONNX Runtime worker threads.

\`\`\`text
passport\_studio\_workspace/
├── pubspec.yaml                       # Dart workspace root
└── apps/
    └── portrait\_flow/                 # Main Material 3 Flutter application
        ├── lib/
        └── assets/models/             # Quantized ONNX weights

\`\`\`

Here is the practical reason for this split. Keeping \`print\_sheet\_composer\` as pure Dart with zero Flutter dependency lets you test millimeter-to-pixel packing math in milliseconds with standard \`dart test\` and even reuse it in a CLI tool or backend. Meanwhile, \`portrait\_matte\_onnx\` isolates native ONNX lifecycle concerns so the app UI only ever sees clean typed results.

---

## 2. On-Device ML Pipeline and Scientific Basis

Generic binary segmentation produces jagged cutouts around loose hair strands and collars. For passport photos placed against bright white or off-white paper, hard binary masks look visibly fake and get rejected by border agencies. You need alpha matting, where every boundary pixel carries a continuous opacity value between 0.0 and 1.0.

### Model Selection

| Role | Primary Model | Fallback / Lite Model | Scientific Basis | Typical Weight (FP16 / INT8) |
| --- | --- | --- | --- | --- |
| \*\*Portrait Matting\*\* | MODNet (photographic checkpoint) | U2-Net† (salient portrait) | Ke et al., AAAI 2022 (arXiv:2011.11961); Qin et al. (arXiv:2005.09007) | \~12 MB (MODNet FP16) / 4.7 MB (U2-Net†) |
| \*\*Face & Landmark Alignment\*\* | BlazeFace (short-range) | Manual user alignment | Bazarevsky et al. (arXiv:1907.05047) | \~0.5 MB |

Let's break down why these specific architectures fit a cross-platform passport app:

\* \*\*MODNet for primary background removal:\*\* Traditional matting networks require a hand-drawn trimap separating definite foreground, definite background, and unknown boundary regions. Ke et al. solved trimap-free portrait matting by decomposing the task into three interdependent branches trained end-to-end: a low-resolution semantic branch built on MobileNetV2 with an efficient ASPP module to locate the full person without holes, a high-resolution detail branch focused strictly on boundaries like hair, and a fusion branch that merges both into a continuous alpha matte. Because it processes a single RGB input image with no trimap, it runs cleanly on mobile and desktop CPUs in roughly 150 to 450 ms at 512x512 resolution.
\* \*\*U2-Net† as the ultra-small footprint option:\*\* Qin et al. designed a two-level nested U-structure using Residual U-blocks (RSU) that captures multi-scale context without relying on heavy classification backbones. Their compressed variant, U2-Net†, weighs just 4.7 MB. It serves as a smart fallback for WebAssembly builds or low-memory Android devices where bundle size is strictly constrained.
\* \*\*BlazeFace for automatic biometric framing:\*\* Bazarevsky et al. introduced a MobileNet-inspired feature extractor paired with a modified SSD anchor scheme that runs in sub-millisecond time on mobile GPUs and very fast on CPUs. Crucially for passport photography, BlazeFace outputs both an axis-aligned face bounding box and 6 facial keypoints: both eye centers, ear tragions, mouth center, and nose tip. From the two eye centers alone, the app computes the exact head roll angle (\`atan2(dy, dx)\`) to auto-level tilted photos and scale the crop box to the target country's eye-line height.

### Inference and Color Decontamination Flow

Running a neural network is only half the job. When you extract a person photographed against a warm beige living room wall and place them on pure \`#FFFFFF\` white, semi-transparent hair pixels still carry beige pigment, creating an ugly halo. The pipeline handles this in five deterministic stages:

1. \*\*EXIF Normalization and Downscaling:\*\* Decode the source bytes in a background isolate, bake EXIF orientation tags into the pixel buffer, and generate a working tensor resized to 512x512 (aspect-preserving letterbox padding) normalized to \`\[-1, 1\]\`.
2. \*\*ONNX Execution:\*\* Run the session via \`flutter\_onnxruntime\` (^1.8.1, wrapping ONNX Runtime 1.28.0) using platform execution providers (CoreML on iOS/macOS, NNAPI or XNNPACK on Android, DirectML or CPU on Windows, CPU/WebGPU on Linux/Web).
3. \*\*Mask Upsampling and Refinement:\*\* Unpad the predicted 512x512 alpha tensor and bilinearly upsample it to match the cropped full-resolution portrait, with optional guided edge smoothing.
4. \*\*Foreground Color Decontamination:\*\* For boundary pixels where alpha sits strictly between 0.05 and 0.95, estimate the true uncontaminated foreground color from neighboring opaque foreground pixels (alpha at least 0.95) to strip residual wall color spill before compositing.
5. \*\*sRGB Compositing:\*\* Composite the decontaminated foreground over the selected solid background color in 24-bit sRGB color space. Do not apply beauty smoothing, skin airbrushing, or generative fills, since passport agencies explicitly reject digitally altered facial features.

---

## 3. Biometric Standards and Print Sheet Geometry

Document presets follow the issuing authority’s published geometry for the application type listed below. Millimeters define the output size; the framing guides and automated assessments are estimates, not an acceptance check.

### Built-In Document Presets

| Document preset | Output size (width × height) | Vertical head measure | Plain background | Official source |
| --- | --- | --- | --- | --- |
| United States passport, print | 2 × 2 in (50.8 × 50.8 mm) | 25–35 mm, including hair | White or off-white | [U.S. Department of State](https://travel.state.gov/en/passports/apply/help/photos.html), [U.S. Embassy](https://pl.usembassy.gov/photo-requirements/) |
| United States visa, print | 2 × 2 in (50.8 × 50.8 mm) | 25–35 mm, including hair | White or off-white | [U.S. Department of State](https://travel.state.gov/content/travel/en/us-visas/visa-information-resources/photos.html) |
| Canada passport, print | 50 × 70 mm | 31–36 mm | White or light-colored | [IRCC](https://www.canada.ca/en/immigration-refugees-citizenship/services/canadian-passports/photos.html) |
| United Kingdom passport, print | 35 × 45 mm | 29–34 mm | Cream or light gray | [HM Passport Office](https://www.gov.uk/photos-for-passports/photo-requirements) |
| France passport and ID, print | 35 × 45 mm | 32–36 mm, excluding hair | Light blue or gray; not white | [Service Public](https://www.service-public.gouv.fr/particuliers/vosdroits/F10619) |
| Australia passport, print | 35 × 45 mm template; 35–40 × 45–50 mm accepted | 32–36 mm | White or light gray | [Australian Consulate photo guide](https://hcmc.vietnam.embassy.gov.au/files/hchi/passport-photo-guidelines.pdf) |
| China passport | 33 × 48 mm | 28–33 mm; crown 3–5 mm from the top | White | [Chinese Embassy photo guide](https://es.china-embassy.gov.cn/lqsw/lingshi1/lingshi2/202506/t20250604_11640934.htm) |
| Japan passport, print | 35 × 45 mm | 32–36 mm; crown 2–6 mm from the top | Plain, no pattern or shadow | [Ministry of Foreign Affairs](https://www.mofa.go.jp/mofaj/toko/passport/ic_photo.html), [dimensions diagram](https://www.mofa.go.jp/mofaj/files/100171389.pdf) |
| South Korea passport, print | 35 × 45 mm | 32–36 mm, excluding hair | White | [Ministry of Foreign Affairs](https://www.passport.go.kr/home/kor/contents.do?menuPos=32) |

Common sizes (25 × 35, 30 × 40, 35 × 45, 40 × 50 and 50 × 70 mm; 1 × 1 and 2 × 2 in) are dimensions only. The former EU / Schengen preset reopens as the 35 × 45 mm size-only template without moving the saved crop. Rules vary by application and consulate; check the [Schengen application guidance](https://home-affairs.ec.europa.eu/policies/schengen/visa-policy/applying-schengen-visa_en) or your issuing office rather than inferring rules from dimensions. Custom presets can still define head ratios, an eye-line band and a background swatch.

### Paper Sizes and N-Up Packing Math

Print shops and home printers work in fixed physical sheet sizes. The app supports 4x6 in (101.6 x 152.4 mm), 5x7 in (127 x 177.8 mm), 3R (89 x 127 mm), A4 (210 x 297 mm), A5 (148 x 210 mm), US Letter (215.9 x 279.4 mm), and custom dimensions.

The layout solver calculates exact pixel and PostScript point conversions using:

$$\\text{px} = \\text{round}\\left(\\frac{\\text{mm}}{25.4} \\times \\text{DPI}\\right), \\qquad \\text{pt} = \\frac{\\text{mm}}{25.4} \\times 72.0$$

Default raster export runs at \*\*300 DPI\*\* (with an optional 600 DPI toggle for high-end dye-sublimation printers), meeting the ICAO Doc 9303 minimum of 300 DPI without visible halftoning or JPEG compression artifacts.

For any chosen photo size $(w\_p, h\_p)$, paper size $(W, H)$, outer safe margin $m$, and inter-photo gutter $g$, the solver evaluates four tiling candidates:

\* Paper portrait with unrotated photos.
\* Paper portrait with photos rotated 90 degrees.
\* Paper landscape with unrotated photos.
\* Paper landscape with photos rotated 90 degrees.

It selects the orientation maximizing copy count $N = \\text{cols} \\times \\text{rows}$, then centers the entire photo block symmetrically on the sheet. For example, placing 2x2 in US passport photos on a standard 4x6 in photo sheet yields 6 copies in a 3x2 grid (or 2x2 with generous cutting margins if the user increases the gutter).

\*\*Cut-mark geometry:\*\* Scissor guides must never intrude into the biometric photo area. Cut marks are drawn as hairline 0.25 pt neutral gray (\`#9E9E9E\`) corner ticks placed strictly inside the gutter and outer margin zones, offset 1.0 mm away from each photo corner.

---

## 4. Modern Dart and Flutter Package Stack

Every dependency below is actively maintained in 2026, supports null-safe Dart 3.12+, and uses federated platform implementations where native hardware is required.

| Concern | Package | Platform Coverage | Implementation Notes |
| --- | --- | --- | --- |
| \*\*ML Inference\*\* | \`flutter\_onnxruntime: ^1.8.1\` | Android, iOS, macOS, Windows, Linux, Web | Wraps ONNX Runtime 1.28.0 natively. Satisfies Google Play 16 KB page-size alignment. Requires iOS 16+ and macOS 14+. |
| \*\*Live Camera\*\* | \`camera: ^0.11.0\` + \`camera\_desktop: ^2.0.0\` | Android, iOS, Web, macOS, Windows, Linux | \`camera\_desktop\` implements \`camera\_platform\_interface\`, giving a single \`CameraController\` API over AVFoundation, Media Foundation, and GStreamer/V4L2. |
| \*\*Gallery & Fallback Capture\*\* | \`image\_picker\` | All 6 platforms | Uses Android 13+ system Photo Picker. Must call \`retrieveLostData()\` at app startup to survive Android low-memory activity kills. |
| \*\*Desktop File Dialogs\*\* | \`file\_selector\` | All 6 platforms | Native Open and Save As dialogs (\`openFile\`, \`getSaveLocation\`) for desktop workflows and saving PDF/PNG sheets to chosen folders. |
| \*\*Pixel Processing\*\* | \`image: ^4.2.0\` | Pure Dart (all platforms) | Runs cleanly inside \`Isolate.run\` or \`compute\` for EXIF baking, resizing, color decontamination, and raster sheet encoding. |
| \*\*PDF & System Printing\*\* | \`pdf\` + \`printing\` (alt: \`dart\_pdf\_printing\`) | All 6 platforms | Generates exact-scale vector-placed PDFs (\`PdfPageFormat\`) and triggers AirPrint, Android PrintManager, Windows, Linux, and macOS print dialogs. |
| \*\*Gallery Export\*\* | \`gal: ^3.0.0\` | Android, iOS, macOS, Windows | Saves finalized JPEG/PNG outputs into a dedicated Passport Studio album with built-in permission handling and typed \`GalException\` errors. |
| \*\*OS Share Sheet\*\* | \`share\_plus\` | All 6 platforms | Uses the modern \`SharePlus.instance.share(ShareParams(...))\` API; pass \`sharePositionOrigin\` on iPadOS to anchor the popover properly. |
| \*\*State Management\*\* | \`flutter\_riverpod: ^3.3.1\` | All 6 platforms | Manages async ML pipeline states (\`AsyncValue\`) and immutable non-destructive edit stacks cleanly. |
| \*\*Navigation\*\* | \`go\_router\` | All 6 platforms | Declarative deep-linkable routes and \`ShellRoute\` support for adaptive desktop/mobile navigation chrome. |

---

## 5. Reusable Packages to Publish on pub.dev

When building this app, three pieces of engineering do not exist as clean, well-architected cross-platform packages on pub.dev today. Existing background remover plugins either bind you to mobile-only ML Kit, bundle an opaque fixed model with no color decontamination, or depend on remote paid APIs. Likewise, no maintained pure-Dart package solves millimeter-accurate N-up print packing with cut marks, and generic image croppers lack ICAO facial proportion rails.

Extracting these three modules into independent packages solves the app's needs while giving back genuinely useful primitives to the Flutter ecosystem.

### Package 1: \`portrait\_matte\_onnx\`

A cross-platform Flutter package for offline human portrait alpha matting, color spill decontamination, and solid-color background compositing backed by \`flutter\_onnxruntime\`. Unlike single-model wrappers, it lets developers swap between MODNet, U2-Net†, or custom ONNX checkpoints via a declarative model profile.

\*\*Core responsibilities:\*\*

\* Manages lazy initialization and safe native disposal of the ONNX session.
\* Executes RGB-to-NCHW tensor normalization and letterbox padding in a background isolate.
\* Exposes continuous raw alpha mattes alongside a ready-to-use \`compositeBackground\` step with boundary color decontamination.
\* Includes a mockable interface so consuming apps can run unit and widget tests without loading native binaries.

\`\`\`dart
import 'dart:typed\_data';
import 'dart:ui';

/// Configuration describing tensor layout and normalization constants for an
/// ONNX portrait matting checkpoint such as MODNet or U2-Net.
///
/// Supply a built-in factory like \[MattingModelSpec.modnetPhotographic\] or
/// define custom dimensions and channel statistics for fine-tuned models.
class MattingModelSpec {
  /// Asset key or local filesystem path pointing to the \`.onnx\` weights file.
  final String modelPath;

  /// Target square spatial resolution expected by the model's input tensor
  /// (for example, 512 for MODNet or 320 for U2-Net).
  final int inputSize;

  /// Per-channel RGB mean subtracted after scaling pixel values to \`\[0, 1\]\`.
  final List&lt;double&gt; channelMean;

  /// Per-channel RGB standard deviation used to divide centered pixel values.
  final List&lt;double&gt; channelStd;

  /// Creates an immutable specification for an ONNX matting network.
  const MattingModelSpec({
    required this.modelPath,
    required this.inputSize,
    required this.channelMean,
    required this.channelStd,
  });

  /// Preset configuration for the standard photographic MODNet checkpoint
  /// (Ke et al., AAAI 2022) expecting 512x512 inputs normalized to \`\[-1, 1\]\`.
  factory MattingModelSpec.modnetPhotographic(String assetPath) =&gt;
      MattingModelSpec(
        modelPath: assetPath,
        inputSize: 512,
        channelMean: const \[0.5, 0.5, 0.5\],
        channelStd: const \[0.5, 0.5, 0.5\],
      );

  /// Preset configuration for the lightweight 4.7 MB U2-Net-p checkpoint
  /// (Qin et al., 2020) expecting 320x320 ImageNet-normalized inputs.
  factory MattingModelSpec.u2NetLite(String assetPath) =&gt; MattingModelSpec(
        modelPath: assetPath,
        inputSize: 320,
        channelMean: const \[0.485, 0.456, 0.406\],
        channelStd: const \[0.229, 0.224, 0.225\],
      );
}

/// Output produced by \[PortraitMatteEngine.extractMatte\], containing both the
/// continuous per-pixel alpha channel and diagnostic timing metadata.
class MatteResult {
  /// Width of the decoded source image and resulting alpha matte in pixels.
  final int width;

  /// Height of the decoded source image and resulting alpha matte in pixels.
  final int height;

  /// Row-major alpha probabilities in \`\[0, 255\]\` matching \`\[width \* height\]\`.
  ///
  /// Retaining the raw matte allows instant background color swaps and edge
  /// threshold adjustments without re-running ONNX inference.
  final Uint8List alphaChannel;

  /// Total wall-clock time spent inside native ONNX inference.
  final Duration inferenceTime;

  /// Creates an immutable matting result.
  const MatteResult({
    required this.width,
    required this.height,
    required this.alphaChannel,
    required this.inferenceTime,
  });
}

/// High-level controller for offline portrait matting and background synthesis.
///
/// Call \[initialize\] once before invoking \[extractMatte\], and always call
/// \[dispose\] when the engine is no longer needed to release native ONNX memory.
abstract class PortraitMatteEngine {
  /// Loads the ONNX model defined by \[spec\] into a native inference session.
  ///
  /// Throws a \[StateError\] if the asset cannot be resolved or if the platform
  /// execution provider fails to initialize.
  Future&lt;void&gt; initialize(MattingModelSpec spec);

  /// Runs trimap-free portrait matting on encoded \[imageBytes\] (JPEG or PNG).
  ///
  /// Decoding, EXIF orientation normalization, and tensor packing execute in a
  /// background isolate so the UI thread remains unblocked.
  Future&lt;MatteResult&gt; extractMatte(Uint8List imageBytes);

  /// Composites the source portrait over a solid \[backgroundColor\] using a
  /// previously computed \[matte\].
  ///
  /// Set \[decontaminateEdges\] to \`true\` to suppress original background color
  /// bleed on semi-transparent hair strands. Adjust \[featherRadiusPx\] to soften
  /// hard transitions around clothing edges. Returns PNG-encoded bytes.
  Future&lt;Uint8List&gt; compositeBackground({
    required Uint8List sourceImageBytes,
    required MatteResult matte,
    required Color backgroundColor,
    bool decontaminateEdges = true,
    double featherRadiusPx = 0.5,
  });

  /// Releases the underlying ONNX Runtime session and native buffers.
  Future&lt;void&gt; dispose();
}

\`\`\`

### Package 2: \`print\_sheet\_composer\`

A pure-Dart layout solver and coordinate engine for N-up print sheets (passport photos, business cards, stickers, trading cards, shipping labels). Zero Flutter imports, zero native plugins.

\*\*Core responsibilities:\*\*

\* Models physical paper sizes and item sizes in exact millimeters.
\* Computes optimal grid packing across portrait and landscape orientations.
\* Generates exact placement rectangles (in millimeters, PDF points, and DPI-scaled pixels) plus non-intrusive cut-mark line segments.
\* Ships with a raster sheet renderer (using \`package:image\`) and a coordinate adapter that plugs directly into \`package:pdf\`.

\`\`\`dart
/// Physical paper or photo dimensions stored canonically in millimeters.
///
/// Storing physical units as the single source of truth eliminates cumulative
/// rounding error when targeting both 72-pt PDF coordinates and 300+ DPI
/// raster photo printers.
class PhysicalSize {
  /// Horizontal span in millimeters. Must be strictly positive.
  final double widthMm;

  /// Vertical span in millimeters. Must be strictly positive.
  final double heightMm;

  /// Creates an immutable physical dimension in millimeters.
  const PhysicalSize(this.widthMm, this.heightMm)
      : assert(widthMm > 0 && heightMm > 0);

  /// Converts inch measurements into canonical millimeters (\`1 in = 25.4 mm\`).
  factory PhysicalSize.fromInches(double widthIn, double heightIn) =&gt;
      PhysicalSize(widthIn \* 25.4, heightIn \* 25.4);

  /// Standard 4x6 inch photo lab print sheet (101.6 x 152.4 mm).
  static const photo4x6 = PhysicalSize(101.6, 152.4);

  /// Standard ISO 216 A4 sheet (210 x 297 mm).
  static const a4 = PhysicalSize(210.0, 297.0);

  /// Standard US Letter sheet (215.9 x 279.4 mm).
  static const usLetter = PhysicalSize(215.9, 279.4);

  /// Converts \[widthMm\] to rounded pixel count at the given \[dpi\].
  int widthPx(int dpi) =&gt; ((widthMm / 25.4) \* dpi).round();

  /// Converts \[heightMm\] to rounded pixel count at the given \[dpi\].
  int heightPx(int dpi) =&gt; ((heightMm / 25.4) \* dpi).round();

  /// Converts \[widthMm\] to PostScript points (\`72 pt = 1 in\`) for PDF layout.
  double get widthPt =&gt; (widthMm / 25.4) \* 72.0;

  /// Converts \[heightMm\] to PostScript points (\`72 pt = 1 in\`) for PDF layout.
  double get heightPt =&gt; (heightMm / 25.4) \* 72.0;

  /// Returns a new \[PhysicalSize\] with width and height swapped.
  PhysicalSize get rotated =&gt; PhysicalSize(heightMm, widthMm);
}

/// A single placed copy on a composed print sheet, expressed in millimeters
/// relative to the sheet's top-left origin.
class SheetPlacement {
  /// Left edge offset from the sheet origin in millimeters.
  final double xMm;

  /// Top edge offset from the sheet origin in millimeters.
  final double yMm;

  /// Placed width in millimeters (reflecting rotation if \[isRotated90\] is true).
  final double widthMm;

  /// Placed height in millimeters.
  final double heightMm;

  /// Indicates whether the source photo should be drawn rotated 90 degrees
  /// clockwise to achieve maximum packing density on the sheet.
  final bool isRotated90;

  /// Creates an immutable placement descriptor.
  const SheetPlacement({
    required this.xMm,
    required this.yMm,
    required this.widthMm,
    required this.heightMm,
    required this.isRotated90,
  });
}

/// Hairline trim mark segment positioned outside photo boundaries so cutting
/// never leaves printed ink inside the finished photograph.
class CutMarkSegment {
  /// Start X coordinate in millimeters.
  final double x1Mm;

  /// Start Y coordinate in millimeters.
  final double y1Mm;

  /// End X coordinate in millimeters.
  final double x2Mm;

  /// End Y coordinate in millimeters.
  final double y2Mm;

  /// Creates an immutable cut-mark vector segment.
  const CutMarkSegment(this.x1Mm, this.y1Mm, this.x2Mm, this.y2Mm);
}

/// Complete, renderer-agnostic layout solution for a print sheet.
class SheetLayoutPlan {
  /// Resolved sheet dimensions after applying optimal orientation.
  final PhysicalSize sheetSize;

  /// Ordered grid placements centered symmetrically on \[sheetSize\].
  final List&lt;SheetPlacement&gt; placements;

  /// Optional hairline corner guides computed in margins and gutters.
  final List&lt;CutMarkSegment&gt; cutMarks;

  /// Total number of photo copies fitted onto the sheet.
  int get copyCount =&gt; placements.length;

  /// Creates an immutable sheet layout plan.
  const SheetLayoutPlan({
    required this.sheetSize,
    required this.placements,
    required this.cutMarks,
  });
}

/// Pure-Dart solver that packs identical rectangular items onto a physical
/// print sheet while honoring printer margins and scissor gutters.
class PrintSheetSolver {
  /// Computes the highest-density centered grid for \[itemSize\] on \[paperSize\].
  ///
  /// \[safeMarginMm\] reserves unprintable border space around all four paper
  /// edges (typically 3.0 to 5.0 mm for home inkjets, 0.0 mm for borderless
  /// photo labs). \[gutterMm\] inserts spacing between adjacent copies.
  /// When \[maxCopies\] is provided, the resulting plan caps placements at that
  /// count while keeping the grid centered. Set \[includeCutMarks\] to generate
  /// offset hairline guides in \[SheetLayoutPlan.cutMarks\].
  static SheetLayoutPlan solve({
    required PhysicalSize paperSize,
    required PhysicalSize itemSize,
    double safeMarginMm = 3.0,
    double gutterMm = 2.0,
    bool allowItemRotation = true,
    bool includeCutMarks = true,
    int? maxCopies,
  }) {
    // Evaluates (sheet portrait/landscape) x (item 0/90 deg) combinations,
    // picks maximum capacity, centers the bounding grid, and derives cut marks.
    throw UnimplementedError();
  }
}

\`\`\`

### Package 3: \`biometric\_crop\_overlay\`

A Flutter Material 3 interactive viewport widget built on \`InteractiveViewer\` / custom \`Matrix4\` gesture transforms that enforces exact aspect-ratio cropping with live ICAO facial alignment rails.

\*\*Core responsibilities:\*\*

\* Renders customizable semi-transparent mask with head-crown band, chin band, horizontal eye-line zone, and vertical symmetry axis.
\* Exposes a controller (\`BiometricCropController\`) with programmatic \`snapToLandmarks(...)\` (consuming BlazeFace or ML Kit coordinates), micro-rotation (\`setRollDegrees\`), and exact pixel-space crop rectangle extraction.
\* Supports mouse scroll-wheel zoom and arrow-key 1 px nudging on desktop, plus pinch-to-zoom and haptic tick feedback on touch devices.

### Publishing Readiness Checklist (pub.dev 160/160 Points)

\* Add \`.pubignore\` inside each package's \`example/android\`, \`example/ios\`, \`example/macos\`, \`example/windows\`, and \`example/linux\` directories to keep published tarballs minimal.
\* Provide \`dart fix\` rename rules in \`lib/fix\_data.yaml\` before any breaking minor/major version bump.
\* Maintain 100% dartdoc coverage on all public libraries, classes, fields, and methods.
\* Include a runnable \`example/\` app, SPDX MIT or BSD-3-Clause license, and CI running \`dart format --output=none --set-exit-if-changed\`, \`flutter analyze\`, and \`flutter test\` across unit and golden tests.

---

## 6. Material 3 Frontend Design and Craft Specification

Most utility photo apps fail on frontend execution. They cram cramped toolbars over the photo, clash bright brand colors against the user's skin tones, and ignore desktop ergonomics. Passport Studio should feel like a precision optical instrument: calm, legible, responsive to every gesture, and visually out of the way of the photograph itself.

### Optical-Neutral Color System and Typography

Skin tones and white passport backgrounds are sensitive to simultaneous contrast. If the surrounding UI is bright purple or stark pure white, users misjudge whether their cutout background looks yellow or gray.

\* \*\*Color Architecture:\*\* Generate the Material 3 theme using \`ColorScheme.fromSeed(seedColor: const Color(0xFF2B5B84), dynamicSchemeVariant: DynamicSchemeVariant.neutral)\` (a restrained technical steel-blue accent with low-chroma neutral surfaces).
\* \*\*Surface Hierarchy:\*\* Use Material 3 tonal surface roles (\`surfaceContainerLowest\` through \`surfaceContainerHighest\`) rather than heavy drop shadows to separate panels.
\* \*\*Adaptive Studio Canvas:\*\* The Preset Home and Export Summary screens respect the system Light/Dark theme. Inside the \*\*Live Camera\*\* and \*\*Photo Editor\*\* workspaces, the canvas backdrop switches deliberately to an optical neutral mid-dark matte (\`#1C1E21\`, roughly 18% reflectance neutral gray) so pure white \`#FFFFFF\` photo borders are unmistakably visible and facial lighting reads accurately.
\* \*\*Typography:\*\* Pair a clean geometric humanist sans (such as Inter or Plus Jakarta Sans) for UI chrome with \`FontFeature.tabularFigures()\` enabled on all numeric readouts (millimeters, DPI, copy counts, rotation degrees). When a user drags the rotation wheel from \`-0.4°\` to \`+1.2°\`, tabular figures prevent horizontal text jitter.

### Adaptive Layout Breakpoints

The app implements Material 3 window size classes so desktop and tablet builds feel native rather than like stretched phone screens.

| Window Class | Width | Navigation Chrome | Editor Layout |
| --- | --- | --- | --- |
| \*\*Compact\*\* (Phones) | Less than 600 dp | Minimal top \`AppBar\` + bottom action bar | Full-width top canvas (60% height) + draggable bottom control sheet with Material 3 \`SegmentedButton\` mode switcher (Crop, Background, Adjust) |
| \*\*Medium\*\* (Tablets / Foldables) | 600 to 839 dp | Collapsible \`NavigationRail\` | 65% canvas left, 35% scrollable inspector panel right |
| \*\*Expanded\*\* (Desktop / Large Tablets) | 840 dp and up | Persistent left preset & step \`NavigationRail\` (extended on wide screens) | Classic 3-pane studio workbench: left workflow rail (72 to 220 dp), central interactive canvas with floating zoom/compare pill, right fixed 320 dp precision inspector |

### Screen-by-Screen Interaction Flow

#### 1. Studio Home and Preset Selector

\* \*\*Hero Entry:\*\* Two prominent Material 3 tonal action cards at the top: \*\*Take Photo\*\* (opens guided camera) and \*\*Import Photo\*\* (opens system photo picker or desktop file dialog, plus drag-and-drop dropzone on desktop/web).
\* \*\*Country & Document Picker:\*\* Search across names and dimensions, or filter by region, Common sizes, or Custom. The blueprint always shows the output dimensions and adds document-specific framing only when applicable.
\* \*\*Recent Local Projects:\*\* Compact horizontal strip of locally cached edit sessions so users can reprint a sheet later in a different paper size without re-taking the photo.

#### 2. Guided Live Camera

\* \*\*Viewfinder Framing:\*\* Live feed from \`camera\` / \`camera\_desktop\` with a frame matching the selected format and a head-and-shoulders guide for document presets.
\* \*\*Real-Time Readiness Indicators:\*\* Running BlazeFace on throttled preview frames (every 150 ms) drives three unobtrusive status pills at the top of the viewfinder: \*\*Distance\*\* (Move closer / Good / Step back), \*\*Head Level\*\* (green when roll is within plus or minus 2 degrees), and \*\*Lighting\*\* (flags harsh left-right luminance imbalance across the face).
\* \*\*Desktop Mirroring Normalization:\*\* \`camera\_desktop\` mirrors macOS and Linux preview/stream frames natively while Windows only mirrors the preview widget. The viewfinder normalizes overlay coordinate transforms per platform so the guide aligns accurately with the user's face on every OS.
\* \*\*Capture Controls:\*\* Large tactile shutter button, 3-second/5-second self-timer toggle for hands-free framing against a wall, and front/rear or multi-webcam switcher.

#### 3. Precision Editor Workbench (Non-Destructive)

All edits live in an immutable \`EditSessionState\` object managed by Riverpod, supporting full undo/redo and instant switching between presets without degrading image quality.

\* \*\*Interactive Canvas:\*\* Powered by \`biometric\_crop\_overlay\`. After EXIF normalization, the editor checks the upright and quarter-turned views with BlazeFace before auto-cropping. If no reliable orientation is found, keep the source orientation for manual framing. The bottom pill offers \*\*Auto-Fit\*\*, \*\*Hold to Compare\*\*, and \*\*Grid Toggle\*\*.
\* \*\*Background Removal Controls:\*\* Matting runs automatically on entry with a subtle directional shimmer sweeping over the image during the sub-second ONNX pass (no jarring full-screen blocking modal). Once cached, tapping background swatches (Pure White, Off-White, Light Gray, Light Blue, Custom Picker) updates the composite immediately. An expandable \*\*Refine Edges\*\* accordion exposes Hair Edge Softness and Spill Suppression sliders, plus an optional manual touch-up brush (restore/erase alpha) for rare tricky clothing collars.
\* \*\*Precision Geometry Controls:\*\* Use the rotation slider from minus 180 to plus 180 degrees in 0.1-degree steps, with a haptic detent when crossing 0 degrees on mobile. Retain subtle brightness correction only.
\* \*\*Live Compliance Verification Bar:\*\* Four live semantic status chips mapped directly to ICAO Doc 9303 checks: Head Proportion, Eye Line Placement, Head Tilt, and Resolution (verifies cropped source exceeds 300 DPI at target print size). Tapping any warning chip highlights the exact guide rail on the canvas and explains how to fix it in one sentence.

#### 4. Print Sheet Composer and Export

\* \*\*True-to-Scale Sheet Preview:\*\* Renders the composed physical paper centered on the workspace with a soft realistic paper elevation shadow, visible margin boundary lines (toggleable), and crisp hairline cut marks. A top status badge displays live tabular output stats, for example: \`4 x 6 in  |  6 copies  |  1200 x 1800 px @ 300 DPI\`.
\* \*\*Export Mode Switcher:\*\* Material 3 \`SegmentedButton\` toggling between \*\*Print Sheet\*\* (multi-copy) and \*\*Digital Single\*\* (exact single-photo file for online visa/passport portals, showing live KB file size readout with a target JPEG quality slider for portals enforcing limits like under 240 KB).
\* \*\*Sheet Controls:\*\* Paper size dropdown/chips, orientation override (Auto / Portrait / Landscape), gutter spacing slider (0 to 5 mm), safe margin slider (0 to 10 mm), and Cut Marks switch.
\* \*\*Output Actions:\*\*
\* \*\*Save to Photos / Disk:\*\* Writes via \`gal\` on mobile/macOS/Windows photo libraries or \`file\_selector\` Save As dialog on desktop.
\* \*\*Print Directly:\*\* Launches native print preview via \`printing\` / \`dart\_pdf\_printing\` with a clear reminder note to select 100% Actual Size (no fit-to-page scaling) in the OS print dialog.
\* \*\*Share PDF / Image:\*\* Triggers \`share\_plus\` for instant AirDrop, email, or photo-kiosk transfer.



### Motion, Haptics, and Accessibility

\* \*\*Easing Curves:\*\* Standardize transitions on Material 3 \`Curves.emphasizedDecelerate\` (300 ms) for entering panels and \`Curves.emphasizedAccelerate\` (200 ms) for dismissals. Use spring physics for crop-bounds rubber-banding when a user drags past the image edge.
\* \*\*Desktop Keyboard Shortcuts:\*\* \`Cmd/Ctrl + O\` (Import), \`Cmd/Ctrl + Z\` and \`Cmd/Ctrl + Shift + Z\` (Undo/Redo), \`Cmd/Ctrl + P\` (Print), \`Space\` (Hold to peek original background), and Arrow keys (1 px crop nudge; \`Shift + Arrow\` for 10 px).
\* \*\*Accessibility:\*\* Every custom canvas control and compliance chip ships with explicit \`Semantics\` descriptions, keyboard focus traversal, and WCAG AA contrast ratios (at least 4.5:1 for labels and 3:1 for non-text guide lines). Honor \`MediaQuery.disableAnimations\` by replacing shimmer and spring transitions with clean cross-fades.

---

## 7. Engineering Edge Cases and Verification Plan

Cross-platform camera and imaging apps tend to break on predictable hardware quirks. Build defenses against these from day one:

\* \*\*Android Activity Process Death:\*\* When launching the system picker or external camera on budget Android devices, the OS can evict the Flutter process while the picker is open. Call \`ImagePicker().retrieveLostData()\` inside the root route initialization so the captured photo is recovered seamlessly on cold restart.
\* \*\*High-Megapixel Memory Pressure:\*\* Modern phones output 24 to 48 MP JPEGs that expand to over 150 MB of raw RGBA pixels in RAM. Keep a downsampled display proxy (max 1600 px longest edge) in memory for 60/120 fps editing, and apply the final crop matrix and upsampled alpha matte to the full-resolution file only during final export inside a dedicated isolate.
\* \*\*Desktop Row Stride Padding:\*\* Live BGRA image streams from \`camera\_desktop\` (especially on macOS) pad scanlines for memory alignment. Always read \`planes\[0\].bytesPerRow\` rather than assuming \`width \* 4\` when converting frames for BlazeFace.
\* \*\*Apple Sandbox Entitlements:\*\* Enable \`com.apple.security.print\` in both \`DebugProfile.entitlements\` and \`Release.entitlements\` on macOS, plus \`NSCameraUsageDescription\`, \`NSPhotoLibraryUsageDescription\`, and \`NSPhotoLibraryAddUsageDescription\` in \`Info.plist\` on iOS and macOS.
\* \*\*Physical Print Scale Verification:\*\* Automated tests catch logic bugs, not printer driver scaling issues. Include a manual QA gate in every release: export an A4 PDF and a 4x6 in JPEG containing 35x45 mm photos, print at 100% scale, and measure the output with a physical millimeter ruler. The printed photo must measure within plus or minus 0.3 mm of 35.0 x 45.0 mm.

### Delivery Milestones

1. \*\*Milestone 1 (Core Pure-Dart Packages):\*\* Build and unit-test \`print\_sheet\_composer\` (100% branch coverage on grid packing, orientation, and cut-mark coordinates) and publish \`0.1.0\` to pub.dev.
2. \*\*Milestone 2 (ONNX Matting Engine):\*\* Implement \`portrait\_matte\_onnx\` with MODNet FP16 and U2-Net† presets, benchmark inference latency and memory on Android, iOS, macOS, Windows, and Web, verify edge decontamination quality on curly/fine hair test sets, and publish \`0.1.0\`.
3. \*\*Milestone 3 (Biometric Crop UI):\*\* Build \`biometric\_crop\_overlay\` with Material 3 guide rails, desktop keyboard/mouse support, golden tests across Compact/Medium/Expanded breakpoints, and publish \`0.1.0\`.
4. \*\*Milestone 4 (App Integration & Polish):\*\* Wire the full Material 3 application (\`camera\` + \`camera\_desktop\`, BlazeFace live guidance, Riverpod non-destructive editor, \`pdf\`/\`printing\`/\`gal\`/\`share\_plus\` export), complete cross-OS print ruler validation, and prepare store builds.