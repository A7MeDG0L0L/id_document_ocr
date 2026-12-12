# Bundled models

All models run on the device through ONNX Runtime. Nothing is downloaded at runtime.

| File | Size (bytes) | SHA-256 | Source | License |
|---|---|---|---|---|
| `assets/models/det_ppocrv5_mobile_v1.onnx` | 4,826,518 | `a431985659dc921974177a95adcfbb90fd9e51989a5e04d70d0b75f597b6e61d` | [PaddlePaddle/PP-OCRv5_mobile_det_onnx](https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det_onnx) `inference.onnx` | Apache-2.0 |
| `assets/models/rec_arabic_ppocrv5_mobile_v1.onnx` | 7,998,947 | `799113ebf267fbe742deb99eb36e8d42c9ddc5291ceacf92add41b4d52a59110` | [PaddlePaddle/arabic_PP-OCRv5_mobile_rec_onnx](https://huggingface.co/PaddlePaddle/arabic_PP-OCRv5_mobile_rec_onnx) `inference.onnx` | Apache-2.0 |
| `assets/models/ppocrv5_arabic_dict_v1.txt` | 2,369 | `7f92f7dbb9b75a4787a83bfb4f6d14a8ab515525130c9d40a9036f61cf6999e9` | EGY-OCR `models/ppocrv5_arabic_dict.txt` (the same list as PaddleOCR's `ppocrv5_arabic_dict.txt`) | Apache-2.0 |

The example app also carries EGY-OCR's fine-tune of that recognizer so the two can be compared. On 82 labeled real
card fronts it was not better on any field (all three names 67% against 77% for the stock model, ID number 93% against
94%), so it is not bundled:

| File | Size (bytes) | SHA-256 | Source | License |
|---|---|---|---|---|
| `example/assets/models/rec_arabic_egyocr_v1.onnx` | 8,023,828 | `cd07e5e33c56b8a8fb3213fc2045b0b4a7ca2dbfb9d1bd7bf158db3a0fe7b0b8` | [EGY-OCR](https://github.com/engkerolesfarouk-eng/EGY-OCR) `models/rec_arabic.onnx` @ `079c5711` | Apache-2.0 |

## Model facts the code relies on

### Detector (DB)
- Input is `[1, 3, H, W]` in BGR order. H and W are multiples of 32, and the long side is at most 960.
- Each channel (B, G, R) is normalized as `(v / 255 - mean) / std`, with mean `[0.485, 0.456, 0.406]` and std
  `[0.229, 0.224, 0.225]`.
- Output is a `[1, 1, H, W]` probability map.
- Post-processing uses `thresh 0.3`, `box_thresh 0.6` and `unclip_ratio 1.5`.

### Recognizer (CTC)
- Input is `[N, 3, 48, W]` in BGR order, normalized as `(v / 255 - 0.5) / 0.5`, and padded so that W ≥ 320.
- Output is `[N, T, 749]`:
  - index 0 is the CTC blank;
  - indices 1–747 are the dictionary lines in order;
  - index 748 is a space.

### Dictionary
- Every Arabic-Indic digit (٠–٩, U+0660–U+0669) appears twice, at lines 685–694 and 716–725. Both copies decode to
  the same digit.
- Eight presentation-form glyphs, including ﷲ, also appear twice. They are folded to their base letters after decoding.

### Reading order
- The recognizer outputs characters in visual (left-to-right image) order, so Arabic runs are reversed after decoding.
- Digit runs stay left to right.
- PaddleOCR's own `pred_reverse` must not be ported: its pattern also reverses Arabic-Indic numbers.
