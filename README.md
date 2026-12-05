# FPGA-Accelerated Spoken Digit Recognition on Zynq SoC

**An embedded hardware/software co-design project combining real-time audio acquisition, digital signal processing and a custom fixed-point CNN accelerator.**

![Vivado](https://img.shields.io/badge/Vivado-2025.1-blue) ![Vitis](https://img.shields.io/badge/Vitis-2025.1-blue) ![FPGA](https://img.shields.io/badge/FPGA-Zynq--7010-orange) ![RTL](https://img.shields.io/badge/RTL-SystemVerilog%20%7C%20VHDL-purple) ![Software](https://img.shields.io/badge/Software-Embedded%20C-green)

## Overview

This project implements an end-to-end spoken-digit recognition demonstrator on a Digilent ZYBO board featuring a Xilinx Zynq-7000 SoC (`xc7z010clg400-1`). The ARM Cortex-A9 processing system (PS) performs audio preprocessing and decision logic, while the programmable logic (PL) executes quantized convolutional neural network inference using a custom RTL accelerator.

The application acquires audio, extracts normalized Log-Mel features, recognizes digits over successive overlapping windows, and checks a four-digit spoken sequence against a demonstration code. An onboard LED indicates a successful match. The design is a keyword-recognition demonstrator, not a secure authentication system.

### Highlights

- Custom VHDL I2S audio interface and clock-domain crossing bridge.
- Two independent AXI DMA engines for audio and CNN transfers.
- Embedded C implementation of a radix-2 FFT and Log-Mel feature extraction.
- Five-layer SystemVerilog CNN with fixed-point arithmetic and on-chip weight and activation storage.
- AXI4-Stream interface with 1,220 input features and 12 output scores.
- Hardware validation using quantized test vectors and spoken audio.
- End-to-end sequence recognition with GPIO-controlled acquisition and LED feedback.

## Contents

- [System architecture](#system-architecture)
- [Audio acquisition](#audio-acquisition)
- [Signal processing](#signal-processing)
- [CNN accelerator](#cnn-accelerator)
- [AXI communication](#axi-communication)
- [Application workflow](#application-workflow)
- [Measured results](#measured-results)
- [Repository structure](#repository-structure)
- [Build and run](#build-and-run)
- [Troubleshooting](#troubleshooting)
- [Limitations and future work](#limitations-and-future-work)

## System architecture

```mermaid
flowchart LR
    A[Audio source] --> B[SSM2603 codec]
    subgraph PL[Programmable logic]
      C[I2S transceiver] --> D[CDC and AXI Stream]
      D --> E[Audio DMA]
      F[CNN DMA] <--> G[AXI Stream CNN wrapper]
      G <--> H[Fixed-point CNN core]
      H <--> I[Weight ROM and activation RAM]
      J[AXI GPIO]
    end
    subgraph PS[Processing system — Cortex-A9]
      K[DDR buffers] <--> L[Sliding audio window]
      L --> M[FFT and Log-Mel]
      M --> N[Normalize and quantize]
      N --> K
      K --> O[Argmax and sequence decoder]
      P[I2C codec configuration]
    end
    B --> C
    P -. I2C .-> B
    E --> K
    K <--> F
    O --> J
    J --> Q[LED feedback]
    R[SW0] --> J
```

*Logical data flow; DMA accesses DDR through the Zynq high-performance AXI interface. Control registers are accessed through the PS general-purpose AXI interface.*

| Processing system (PS) | Programmable logic (PL) |
| --- | --- |
| Codec initialization over I2C | I2S transmit/receive and CDC |
| Audio buffers and DMA management | AXI DMA and SmartConnect |
| FFT, Mel filtering and normalization | Custom CNN inference core |
| Input quantization and output argmax | MAC datapaths, ROM and RAM |
| Temporal filtering and code comparison | GPIO and debug ILA cores |

## Audio acquisition

The SSM2603 codec is configured for 16 kHz audio. The I2S interface receives stereo samples with 24-bit precision, sign-extends each sample to a 32-bit stream word, and transfers data across the audio and AXI clock domains. The software uses the left channel for recognition.

| Parameter | Value |
| --- | ---: |
| Sampling rate | 16,000 Hz |
| Audio sample precision | 24 bits |
| AXI audio word width | 32 bits |
| Audio DMA buffer | 1,024 bytes |
| Stereo sample pairs per DMA packet | 128 |
| Nominal audio duration per packet | 8 ms |
| AXI system clock | 100 MHz |

The audio path also supports loopback for bring-up and debugging. DMA buffers are aligned to 64 bytes, and cache maintenance is performed around transfers.

## Signal processing

The Cortex-A9 implements feature extraction directly in C. A one-second sliding window is updated with 1,600 new samples at each nominal 100 ms hop.

```mermaid
flowchart LR
    A[16000 audio samples] --> B[61 overlapping frames]
    B --> C[Hann window]
    C --> D[512-point FFT]
    D --> E[257 power bins]
    E --> F[20 Mel bands]
    F --> G[Log and normalization]
    G --> H[1220 signed INT16 features]
```

| Parameter | Value |
| --- | ---: |
| Window length | 16,000 samples / 1 s |
| Inference hop | 1,600 samples / 100 ms of acquired audio |
| STFT frame length | 512 samples / 32 ms |
| STFT frame step | 256 samples / 16 ms |
| FFT length | 512 |
| Nonredundant spectrum bins | 257 |
| Mel bands | 20 |
| Feature shape | 61 × 20 × 1 |
| Input payload | 1,220 × 16 bits = 2,440 bytes |

The number of frames is `floor((16000 - 512) / 256) + 1 = 61`. The power spectrum is computed from the real and imaginary FFT outputs, followed by multiplication with the stored Mel filter-bank coefficients. The logarithm uses an epsilon of `1e-6`.

The normalization constants are `mean = -4.876829` and `std = 4.9804883`. Each normalized feature is converted to a signed 16-bit fixed-point representation with 13 fractional bits (Q2.13, excluding the sign bit):

```text
normalized = (log_mel - mean) / std
q = saturate_int16(round(normalized * 8192))
```

Features are serialized in time-major order (`t * 20 + mel_index`). Any replacement model must preserve the preprocessing, tensor layout and fixed-point scaling conventions, or update both the software and RTL accordingly.

## CNN accelerator

The accelerator implements five parameterized layers in SystemVerilog, exposed to the Zynq system through a VHDL AXI4-Stream wrapper.

| Layer | Operation | Output shape | Weights | Requantization shift |
| --- | --- | --- | ---: | ---: |
| Input | Log-Mel features | 61 × 20 × 1 | — | — |
| L0 | 3×3 convolution, ReLU, 2×2 max pooling | 30 × 10 × 16 | 144 | 8 |
| L1 | 3×3 convolution, ReLU, 2×2 max pooling | 15 × 5 × 32 | 4,608 | 6 |
| L2 | 3×3 convolution, ReLU, 2×2 max pooling | 7 × 2 × 64 | 18,432 | 8 |
| L3 | Dense, ReLU | 64 | 57,344 | 8 |
| L4 | Dense, linear output | 12 | 768 | 8 |

Total: **81,296 weight coefficients** (excluding biases). The final layer produces signed class scores rather than probabilities.

### Fixed-point datapath

| Quantity | Width |
| --- | ---: |
| Activation | 16 bits |
| Weight | 8 bits |
| Bias | 32 bits |
| Accumulator | 48 bits |

The architecture uses sequential multiply-accumulate operations, layer-specific requantization, optional ReLU and max pooling, and intermediate activation memory. Weight ROMs are initialized from `.mem` files. Block RAM inference for weight storage and narrower address/counter arithmetic were key implementation optimizations on the resource-constrained Zynq-7010.

### RTL modules

| Module | Responsibility |
| --- | --- |
| `cnn_top.sv` | Top-level network integration |
| `cnn_ctrl.sv` | Layer execution control |
| `cnn_layer.sv` | Convolution and dense layer datapaths |
| `dsp.sv` | Multiply-accumulate arithmetic |
| `requant.sv` | Fixed-point rescaling |
| `act_ram.sv` | Activation storage |
| `cnn_params.vh` | Layer dimensions and arithmetic configuration |
| `axi_cnn_test.vhd` | AXI4-Stream wrapper for the actual CNN |
| `weights_L*.mem`, `bias_L*.mem` | Quantized network parameters |

The IP retains its original development name `axi_cnn_test`, but the final packaged revision 8 contains the actual CNN accelerator, not merely a dummy DMA test core.

## AXI communication

| Interface | Function |
| --- | --- |
| PS GP0 | Access to DMA and peripheral control registers |
| PS HP0 | DMA access to DDR memory |
| Audio DMA (`0x40400000`) | Audio stream to/from memory |
| CNN DMA (`0x40410000`) | Feature input and inference output |
| CNN AXI4-Stream | 16-bit input and output words |

Each inference transfers 2,440 bytes to the CNN (MM2S) and receives 24 bytes (S2MM). The wrapper collects the feature tensor, launches the CNN, waits for completion and streams the 12 results. AXI handshakes and `TLAST` delimit the transactions.

The software arms the receive channel first, starts the transmit channel, waits for both transfers to complete and invalidates the output cache before interpreting the scores as signed 16-bit values.

## Application workflow

1. Initialize GPIO, codec, both DMA engines, FFT tables and the global timer.
2. Wait for SW0 to be enabled.
3. Acquire audio and fill the sliding window.
4. Compute features and run CNN inference at each nominal hop.
5. Store predicted classes and raw scores for 61 windows over seven seconds of acquired samples.
6. Apply a five-window majority filter, identify stable digit groups and select the four longest groups in chronological order.
7. Compare the resulting sequence with the demonstration code configured in `main.c`, update the LED and export diagnostic scores over UART.
8. Return SW0 to zero before starting the next session.

Classes 0–9 represent digits; class 10 is used as silence in observed tests. The hardware exposes 12 classes; the exact semantic label of class 11 should be confirmed against the original training/export configuration. The sequence decoder excludes non-digit classes.

## Measured results

Development-board measurements from the working implementation (not an independent benchmark suite):

| Metric | Observed value |
| --- | ---: |
| PS Log-Mel preprocessing | approximately 10.77 ms |
| CNN inference including DMA | approximately 27.21 ms |
| Combined processing latency | approximately 37.98 ms |
| Nominal inference hop | 100 ms of acquired samples |
| Setup WNS | +0.186 ns |
| Hold WHS | +0.008 ns |
| Setup TNS / hold THS | 0 ns / 0 ns |

The processing latency is below the nominal hop budget. This does **not** establish continuous gap-free real-time acquisition: the current blocking software can introduce acquisition gaps. Seven seconds refers to accumulated samples, not necessarily wall-clock time.

A quantized test vector produced the expected digit-0 prediction on the FPGA. Additional audio tests with spoken digits 0, 1 and 2, and silence, produced the expected observed classes. A full classification accuracy benchmark and final FPGA resource utilization report are not yet included; no accuracy or speedup claim is made without those measurements.

## Repository structure

```text
.
├── SoC_Project_2026/
│   ├── SoC_project.xpr                 # Vivado project
│   ├── SoC_project.srcs/                # Block design, constraints, sources
│   ├── ip_repo/
│   │   ├── AXI_CNN_1_0/                 # Packaged CNN IP and parameters
│   │   └── AXI_I2S_1_0/                 # Packaged audio IP
│   └── cnn_wrapper_16_real.xsa          # Working hardware export
├── Software2_PS/
│   ├── app_component_16Khz/
│   │   ├── src/
│   │   │   ├── main.c
│   │   │   ├── mel_weights.h
│   │   │   └── cnn_test_vectors.h
│   │   ├── audio_functions.c
│   │   ├── audio_functions.h
│   │   └── vitis-comp.json
│   └── platform_16Khz/                  # Platform configuration
├── Sources/                            # Supplementary development sources
└── .gitignore
```

The packaged IP directories and the Vitis application are the primary sources for the final integrated design. Supplementary files in `Sources/` may represent earlier development versions. Generated synthesis results, BSP files and caches are deliberately excluded.

## Build and run

### 1. Prerequisites

- Digilent ZYBO with Zynq-7010 (`xc7z010clg400-1`), USB programming/UART cable and a compatible audio input source.
- AMD Vivado 2025.1 and Vitis Unified IDE 2025.1 with Zynq-7000 device support.
- Git and a serial terminal.

The project was developed on Windows. The clean-clone procedure below is a reconstruction guide, not yet verified end-to-end on a separate machine. Keep the original working project and XSA intact while testing it.

### 2. Clone

```bash
git clone https://github.com/Rach0005/fpga_Soc_spoken_digit_recognition.git
cd fpga_Soc_spoken_digit_recognition
```

### 3. Option A — Use the existing hardware export (recommended for first bring-up)

Use `SoC_Project_2026/cnn_wrapper_16_real.xsa` to create a new Vitis platform component. This avoids an initial synthesis and implementation run. If a hardware-programming bitstream is unavailable from the export, use Option B to generate it.

### 4. Option B — Rebuild the hardware in Vivado

1. Open `SoC_Project_2026/SoC_project.xpr` in Vivado 2025.1.
2. In **Settings → IP → Repository**, remove stale machine-specific repositories and add the cloned `SoC_Project_2026/ip_repo` directory. Alternatively, run the following in the Tcl console:

   ```tcl
   set repo [file normalize [file join [get_property DIRECTORY [current_project]] ip_repo]]
   set_property IP_REPO_PATHS [list $repo] [current_project]
   update_ip_catalog -rebuild
   get_property XML_FILE_NAME [get_ipdefs -all *axi_cnn_test*]
   get_property CORE_REVISION [get_ipdefs -all *axi_cnn_test*]
   ```

   Verify that the XML path is inside the clone and the CNN revision is 8. The audio IP should be available as well.
3. Open `top.bd`, run `report_ip_status`, then `validate_bd_design -force` and `save_bd_design`. Review warnings and resolve any errors before continuing.
4. Generate block-design output products. If the generated HDL wrapper is missing, right-click the block design, select **Create HDL Wrapper**, and let Vivado manage it. Ensure the intended wrapper is the top module.
5. Run synthesis, implementation and bitstream generation. Check utilization and timing reports before programming hardware.
6. Export hardware with the bitstream included (**File → Export → Export Hardware**), using a new XSA filename or a separate build directory to preserve the known working export.

Do not upgrade IP versions automatically unless required. Rebuilding with a different Vivado release may change generated IP and timing results.

### 5. Recreate the Vitis platform and application

1. Open Vitis Unified IDE 2025.1 and select a fresh workspace.
2. Create a **Platform Component** using the XSA from Option A or B.
3. Select `ps7_cortexa9_0`, OS `standalone`, and build the platform/BSP.
4. Create an application component targeting that standalone domain. Import the application sources from `Software2_PS/app_component_16Khz/`, preserving the relative location of `audio_functions.h` and the `src/` directory. Ensure `audio_functions.c` is included in the compilation and `mel_weights.h` and `cnn_test_vectors.h` are accessible.
5. Preserve the existing application linker script and build configuration where applicable. Ensure the math library is linked if required by the toolchain (`-lm`).
6. Build the application and check that all DMA, GPIO and I2C identifiers resolve against the newly generated `xparameters.h`.

**Portability note:** the committed platform JSON contains a machine-specific absolute XSA path. Recreating the platform with the local XSA is preferable to reusing that path unchanged. Generated BSP, platform export and FSBL directories are not committed. If importing the original component, update its platform reference and regenerate these products. The source tree has not yet been validated through an automated clean build.

### 6. Program and test the board

1. Connect the ZYBO via USB/JTAG and attach a suitable line-level audio source to the audio input. Avoid feeding speaker-level signals into the codec.
2. Select the hardware debug/run configuration in Vitis, program the FPGA and initialize the PS using the matching hardware platform.
3. Open the serial terminal using the baud rate configured in the generated BSP (check the UART configuration if output is unreadable).
4. Run the application and check the startup messages.
5. Enable SW0 and speak four separated digits corresponding to the demonstration sequence in `main.c`.
6. Inspect UART predictions and the resulting sequence; observe LED feedback. Return SW0 to zero before repeating.

### 7. Recommended validation order

| Test | Expected observation |
| --- | --- |
| Audio loopback | Audible input reproduced on the output |
| DMA audio reception | 1,024-byte packets complete without hanging |
| Fixed CNN test vector | Signed class scores and expected argmax |
| Single spoken digit | Corresponding stable predicted digit |
| Silence | Non-digit output ignored by decoder |
| Four-digit sequence | Correct sequence printed, LED indicates match |
| Incorrect sequence | LED does not indicate a successful match |

Use the existing test helpers in `main.c` and `cnn_test_vectors.h` for isolated CNN validation; enable the relevant helper in a temporary test build if needed rather than changing the released application behavior.

## Troubleshooting

| Symptom | Checks |
| --- | --- |
| CNN IP missing in Vivado | Verify local `IP_REPO_PATHS`, rebuild catalog, check `component.xml` and revision |
| Missing HDL or memory initialization file | Verify packaged IP `src/` contents and regenerate output products |
| Missing block-design wrapper | Generate the HDL wrapper and select the correct top module |
| FPGA resource overflow | Confirm block-ROM inference is preserved; inspect BRAM/LUT utilization |
| Negative timing slack | Review critical paths, counter/address widths and clock constraints |
| DMA never completes | Check clocks, resets, transfer byte lengths, ready/valid and TLAST; use ILA |
| Invalid CNN scores | Check feature ordering, scaling, signed interpretation, cache maintenance and matching weight files |
| Vitis platform/XSA error | Recreate or update the platform from the correct local XSA and rebuild the BSP |
| Debug initialization stalls | Verify JTAG connection, board power, target visibility and matching hardware platform |
| Wrong audio predictions | Check codec sample rate, input channel, gain, normalization and model compatibility |

## Limitations and future work

- Implement continuous audio capture with ping-pong DMA buffers or interrupt-driven acquisition to avoid gaps.
- Measure actual wall-clock session duration and end-to-end latency under sustained operation.
- Publish reproducible test-set accuracy and per-class confusion matrix using the original model and preprocessing.
- Publish final LUT, FF, BRAM and DSP utilization and compare with a CPU-only baseline.
- Add portable Vivado/Vitis build scripts and clean-clone validation.
- Archive training, quantization and export scripts with class mapping and model provenance, where redistribution is permitted.
- Improve sequence decoding for repeated digits, extra digits and noisy input.

The demonstration uses a fixed code in software and does not verify speaker identity, resist replay attacks or provide production-grade access control. Do not use it to protect real assets.

## Tools and credits

Developed as an engineering hardware/software co-design project using AMD Vivado and Vitis, SystemVerilog, VHDL and embedded C. The CNN parameters are stored as exported fixed-point memory initialization files.

Project repository: [Rach0005/fpga_Soc_spoken_digit_recognition](https://github.com/Rach0005/fpga_Soc_spoken_digit_recognition).

Contribution and licensing details should be finalized with the project team. No blanket open-source license is asserted here; third-party components remain subject to their respective terms.
