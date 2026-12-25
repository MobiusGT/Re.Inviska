# Matroska CodecID → Output Extension Reference

Clean-room behavior specification for `CodecExtensionMapper` and `MKVExtractRunner`, distilled from the public Matroska CodecID registry (RFC 9559) and `mkvextract` CLI behavior. MIT-compatible; contains no copied third-party code.

## Matching Rules

1. Normalize `codec_id` by trimming whitespace/newlines and uppercasing ASCII characters.
2. Check exact matches first, then codec-specific inspection (`V_MS/VFW/FOURCC`), then prefix matches (`V_REAL/`, `A_DTS/`, `A_AAC/`, `A_REAL/`).
3. Any unrecognized or empty `codec_id` falls back to `bin` with `requiresRawMode = true`.

## Video Codecs

| Matroska `codec_id` | Output Extension | Notes |
|---------------------|------------------|-------|
| `V_MPEG4/ISO/AVC` | `h264` | Annex B H.264 / AVC elementary stream |
| `V_MPEGH/ISO/HEVC` | `h265` | Annex B H.265 / HEVC elementary stream |
| `V_AV1` | `ivf` | IVF container |
| `V_VP8`, `V_VP9` | `ivf` | IVF container |
| `V_MPEG1`, `V_MPEG2` | `mpg` | MPEG-1 / MPEG-2 elementary stream |
| `V_THEORA` | `ogg` | Ogg container |
| `V_REAL/*` (`RV10`, `RV20`, `RV30`, `RV40`, …) | `rm` | RealMedia container |
| `V_VC1` | `vc1` | VC-1 elementary stream |
| `V_MS/VFW/FOURCC` | `vc1` or `avi` | Inspect `BITMAPINFOHEADER.biCompression` FourCC (bytes `16..19` of `codec_private_data` hex, chars `32..<40`): if ASCII `"WVC1"` (`57564331`, case-insensitive), map to `vc1`; otherwise `avi`. |

## Audio Codecs

| Matroska `codec_id` | Output Extension | Notes |
|---------------------|------------------|-------|
| `A_TRUEHD` | `thd` | Dolby TrueHD |
| `A_MLP` | `mlp` | Meridian Lossless Packing |
| `A_EAC3` | `eac3` | Dolby Digital Plus (E-AC-3) |
| `A_AC3` | `ac3` | Dolby Digital (AC-3) |
| `A_DTS`, `A_DTS/*` | `dts` | DTS, DTS-ES, DTS Express, DTS-HD MA (`A_DTS/LOSSLESS`, `A_DTS/EXPRESS`, …) |
| `A_OPUS` | `opus` | Ogg Opus |
| `A_FLAC` | `flac` | Native FLAC |
| `A_AAC`, `A_AAC/*` | `aac` | ADTS AAC (`A_AAC/MPEG4/LC`, `A_AAC/MPEG2/LC/SBR`, …) |
| `A_ALAC` | `caf` | Apple Lossless in Core Audio Format |
| `A_VORBIS` | `ogg` | Ogg Vorbis |
| `A_MPEG/L3` | `mp3` | MPEG Layer III |
| `A_MPEG/L2` | `mp2` | MPEG Layer II |
| `A_MPEG/L1` | `mp1` | MPEG Layer I |
| `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE` | `wav` | RIFF WAVE (PCM integer little/big endian and IEEE float) |
| `A_TTA1` | `tta` | True Audio |
| `A_WAVPACK4` | `wv` | WavPack |
| `A_REAL/*` (`14_4`, `28_8`, `COOK`, `SIPR`, `ATRC`, `RALF`, …) | `rm` | RealMedia container |

## Subtitle Codecs

| Matroska `codec_id` | Output Extension | Companion Extensions | Notes |
|---------------------|------------------|----------------------|-------|
| `S_TEXT/UTF8`, `S_TEXT/ASCII` | `srt` | — | SubRip text subtitles |
| `S_TEXT/ASS`, `S_ASS` | `ass` | — | Advanced SubStation Alpha |
| `S_TEXT/SSA`, `S_SSA` | `ssa` | — | SubStation Alpha |
| `S_HDMV/PGS` | `sup` | — | Blu-ray Presentation Graphic Stream |
| `S_HDMV/TEXTST` | `textst` | — | Blu-ray HDMV TextST |
| `S_TEXT/WEBVTT` | `vtt` | — | WebVTT |
| `S_VOBSUB` | `sub` | `idx` | DVD VobSub (`mkvextract` writes both `.sub` and `.idx`) |
| `S_DVBSUB` | `dvbsub` | — | DVB bitmap subtitles |
| `S_TEXT/USF` | `usf` | — | Universal Subtitle Format |
| `S_KATE` | `ogg` | — | Ogg Kate |

## Unknown Fallback & `--raw` Scoping

- Unrecognized or empty `codec_id` values map to `bin` with `requiresRawMode = true`.
- In `mkvextract` (`tracks` mode), `--raw` is a **per-track** option that applies strictly to the immediately following `TID:dest` specification (verified against `man mkvextract` and live `mkvextract` execution):
  - Emit `"--raw"` directly before each unknown-fallback `TID:dest` entry inside the `tracks` mode group (e.g., `tracks 0:known.srt --raw 1:unknown.bin 2:known.ass --raw 3:unknown2.bin`).
  - Known tracks never receive `--raw`, and multiple unknown tracks each receive their own `--raw` flag in the same single-pass invocation.

## Companion File Atomicity (`S_VOBSUB`)

- Because `mkvextract` writes both `<stem>.sub` and `<stem>.idx` for `S_VOBSUB`, `MKVExtractRunner` treats the primary output and every companion output as one atomic unit:
  - **Collision detection & reservation:** Check disk existence and APFS case-folded in-batch reservations across both primary and companion paths.
  - **Skip:** Skip the track if either `.sub` or `.idx` already exists or is reserved.
  - **Auto-rename:** Increment `(1)`, `(2)`, … until both primary and companion paths are free, then reserve all of them.
  - **Overwrite:** Allow overwriting existing regular files while still preventing intra-batch collisions across primaries and companions.
  - **Pre-launch link guard:** Reject symlinks (including dangling symlinks), hard links (`referenceCount != 1`), and non-regular files at both primary and companion paths before spawning `mkvextract`.
