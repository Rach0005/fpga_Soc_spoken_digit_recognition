import math
import threading
import tkinter as tk
from tkinter import messagebox

import customtkinter as ctk
import numpy as np
import sounddevice as sd
import serial
import serial.tools.list_ports


# =========================================================
# THEME
# =========================================================
BG = "#050B18"
CARD = "#0D1730"
CARD_2 = "#101D3B"
BORDER = "#1B2B54"

TEXT = "#EEF3FF"
TEXT_SOFT = "#9EB0D6"
TEXT_DIM = "#7487AE"

ACCENT = "#62F0D0"
ACCENT_2 = "#A792FF"
ACCENT_3 = "#5BE7F8"


# =========================================================
# AUDIO ENGINE
# Live microphone -> PC output -> analog cable -> ZYBO line in
# =========================================================
class AudioBridge:
    def __init__(self, status_callback=None):
        self.stream = None
        self.running = False
        self.status_callback = status_callback
        self.gain = 0.65
        self.input_device = None
        self.output_device = None
        self.samplerate = 48000
        self.blocksize = 1024
        self.input_channels = 1
        self.output_channels = 2

    def log(self, msg):
        if self.status_callback:
            self.status_callback(msg)

    def list_input_devices(self):
        items = []
        devices = sd.query_devices()
        for idx, d in enumerate(devices):
            if d["max_input_channels"] > 0:
                label = f"{idx} - {d['name']}"
                items.append((idx, label))
        return items

    def list_output_devices(self):
        items = []
        devices = sd.query_devices()
        for idx, d in enumerate(devices):
            if d["max_output_channels"] > 0:
                label = f"{idx} - {d['name']}"
                items.append((idx, label))
        return items

    def set_config(self, input_device, output_device, samplerate=48000, gain=0.65, blocksize=1024):
        self.input_device = input_device
        self.output_device = output_device
        self.samplerate = int(samplerate)
        self.gain = float(gain)
        self.blocksize = int(blocksize)

    def _callback(self, indata, outdata, frames, time_info, status):
        if status:
            self.log(f"Audio status: {status}")

        # input -> mono
        mono = indata[:, :1].copy() * self.gain

        # clip
        mono = np.clip(mono, -1.0, 1.0)

        # duplicate to output channels
        if self.output_channels == 1:
            outdata[:] = mono
        else:
            outdata[:] = np.repeat(mono, self.output_channels, axis=1)

    def start(self):
        if self.running:
            return

        if self.input_device is None or self.output_device is None:
            raise RuntimeError("Input/output devices not selected.")

        in_info = sd.query_devices(self.input_device, "input")
        out_info = sd.query_devices(self.output_device, "output")

        self.input_channels = 1 if in_info["max_input_channels"] >= 1 else 0
        self.output_channels = 2 if out_info["max_output_channels"] >= 2 else 1

        if self.input_channels == 0:
            raise RuntimeError("Selected input device has no usable input channel.")

        try:
            self.stream = sd.Stream(
                device=(self.input_device, self.output_device),
                samplerate=self.samplerate,
                blocksize=self.blocksize,
                dtype="float32",
                channels=(self.input_channels, self.output_channels),
                callback=self._callback,
                latency="low",
            )
            self.stream.start()
            self.running = True
            self.log("Microphone link active.")
        except Exception as e:
            self.stream = None
            self.running = False
            raise RuntimeError(f"Cannot start audio stream: {e}")

    def stop(self):
        try:
            if self.stream is not None:
                self.stream.stop()
                self.stream.close()
        finally:
            self.stream = None
            self.running = False
            self.log("Microphone link stopped.")


# =========================================================
# SERIAL ENGINE
# Optional diagnostics only
# =========================================================
class SerialMonitor:
    def __init__(self, line_callback=None, status_callback=None):
        self.ser = None
        self.thread = None
        self.running = False
        self.line_callback = line_callback
        self.status_callback = status_callback

    def log_status(self, msg):
        if self.status_callback:
            self.status_callback(msg)

    def log_line(self, msg):
        if self.line_callback:
            self.line_callback(msg)

    def list_ports(self):
        return [p.device for p in serial.tools.list_ports.comports()]

    def connect(self, port, baudrate=115200):
        if self.running:
            return

        self.ser = serial.Serial(port, baudrate, timeout=0.1)
        self.running = True
        self.thread = threading.Thread(target=self._reader, daemon=True)
        self.thread.start()
        self.log_status(f"UART connected on {port}")

    def _reader(self):
        while self.running and self.ser:
            try:
                if self.ser.in_waiting:
                    line = self.ser.readline().decode(errors="ignore").strip()
                    if line:
                        self.log_line(line)
            except Exception as e:
                self.log_status(f"UART error: {e}")
                break

        self.running = False

    def disconnect(self):
        self.running = False
        try:
            if self.ser:
                self.ser.close()
        finally:
            self.ser = None
            self.log_status("UART disconnected.")


# =========================================================
# SETTINGS WINDOW
# =========================================================
class SettingsWindow(ctk.CTkToplevel):
    def __init__(self, parent):
        super().__init__(parent)
        self.parent = parent

        self.title("NEUROLOCK Settings")
        self.geometry("760x520")
        self.resizable(False, False)
        self.configure(fg_color=BG)

        self.transient(parent)
        self.grab_set()

        self.inputs = self.parent.audio.list_input_devices()
        self.outputs = self.parent.audio.list_output_devices()

        self.input_labels = [label for _, label in self.inputs] or ["No input device"]
        self.output_labels = [label for _, label in self.outputs] or ["No output device"]

        self.input_var = ctk.StringVar(value=self.parent.current_input_label or (self.input_labels[0] if self.input_labels else ""))
        self.output_var = ctk.StringVar(value=self.parent.current_output_label or (self.output_labels[0] if self.output_labels else ""))
        self.rate_var = ctk.StringVar(value=str(self.parent.sample_rate))
        self.gain_var = ctk.DoubleVar(value=self.parent.tx_gain)

        title = ctk.CTkLabel(
            self,
            text="Audio Routing Settings",
            font=ctk.CTkFont(size=28, weight="bold"),
            text_color=TEXT,
        )
        title.pack(pady=(24, 6))

        sub = ctk.CTkLabel(
            self,
            text="Choose your microphone and the PC output connected to the ZYBO line input.",
            font=ctk.CTkFont(size=15),
            text_color=TEXT_SOFT,
        )
        sub.pack(pady=(0, 20))

        card = ctk.CTkFrame(self, fg_color=CARD, corner_radius=22, border_width=1, border_color=BORDER)
        card.pack(fill="both", expand=True, padx=24, pady=10)

        for i in range(4):
            card.grid_rowconfigure(i, weight=1)
        card.grid_columnconfigure(1, weight=1)

        # input
        ctk.CTkLabel(card, text="Microphone input", text_color=TEXT, font=ctk.CTkFont(size=17, weight="bold")).grid(
            row=0, column=0, sticky="w", padx=20, pady=(24, 8)
        )
        self.input_menu = ctk.CTkOptionMenu(
            card, values=self.input_labels, variable=self.input_var,
            fg_color=CARD_2, button_color=ACCENT_2, button_hover_color=ACCENT_2,
            text_color=TEXT, dropdown_fg_color=CARD_2
        )
        self.input_menu.grid(row=0, column=1, sticky="ew", padx=20, pady=(24, 8))

        # output
        ctk.CTkLabel(card, text="PC output to ZYBO", text_color=TEXT, font=ctk.CTkFont(size=17, weight="bold")).grid(
            row=1, column=0, sticky="w", padx=20, pady=8
        )
        self.output_menu = ctk.CTkOptionMenu(
            card, values=self.output_labels, variable=self.output_var,
            fg_color=CARD_2, button_color=ACCENT_2, button_hover_color=ACCENT_2,
            text_color=TEXT, dropdown_fg_color=CARD_2
        )
        self.output_menu.grid(row=1, column=1, sticky="ew", padx=20, pady=8)

        # sample rate
        ctk.CTkLabel(card, text="Sample rate", text_color=TEXT, font=ctk.CTkFont(size=17, weight="bold")).grid(
            row=2, column=0, sticky="w", padx=20, pady=8
        )
        self.rate_menu = ctk.CTkOptionMenu(
            card, values=["16000", "32000", "44100", "48000"], variable=self.rate_var,
            fg_color=CARD_2, button_color=ACCENT_2, button_hover_color=ACCENT_2,
            text_color=TEXT, dropdown_fg_color=CARD_2
        )
        self.rate_menu.grid(row=2, column=1, sticky="ew", padx=20, pady=8)

        # gain
        ctk.CTkLabel(card, text="Transmit level", text_color=TEXT, font=ctk.CTkFont(size=17, weight="bold")).grid(
            row=3, column=0, sticky="w", padx=20, pady=8
        )
        gain_frame = ctk.CTkFrame(card, fg_color="transparent")
        gain_frame.grid(row=3, column=1, sticky="ew", padx=20, pady=8)
        gain_frame.grid_columnconfigure(0, weight=1)

        self.gain_slider = ctk.CTkSlider(gain_frame, from_=0.10, to=1.20, variable=self.gain_var, progress_color=ACCENT)
        self.gain_slider.grid(row=0, column=0, sticky="ew", padx=(0, 12))
        self.gain_value = ctk.CTkLabel(gain_frame, text=f"{self.gain_var.get():.2f}", text_color=TEXT)
        self.gain_value.grid(row=0, column=1)

        self.gain_slider.configure(command=self._update_gain_label)

        info = ctk.CTkLabel(
            card,
            text="Tip: if the sound is too strong in the headset / ZYBO path, reduce the transmit level below 0.65.",
            text_color=TEXT_DIM,
            font=ctk.CTkFont(size=13),
            justify="left",
            wraplength=620,
        )
        info.grid(row=4, column=0, columnspan=2, sticky="w", padx=20, pady=(10, 10))

        btns = ctk.CTkFrame(self, fg_color="transparent")
        btns.pack(fill="x", padx=24, pady=(0, 22))

        ctk.CTkButton(
            btns, text="Refresh devices", width=150,
            fg_color=CARD_2, hover_color="#1A2A50",
            command=self._refresh_devices
        ).pack(side="left", padx=(0, 10))

        ctk.CTkButton(
            btns, text="Apply", width=140,
            fg_color=ACCENT, text_color="#07201C", hover_color="#79F5DB",
            command=self._apply
        ).pack(side="right")

    def _update_gain_label(self, _=None):
        self.gain_value.configure(text=f"{self.gain_var.get():.2f}")

    def _refresh_devices(self):
        self.inputs = self.parent.audio.list_input_devices()
        self.outputs = self.parent.audio.list_output_devices()

        self.input_labels = [label for _, label in self.inputs] or ["No input device"]
        self.output_labels = [label for _, label in self.outputs] or ["No output device"]

        self.input_menu.configure(values=self.input_labels)
        self.output_menu.configure(values=self.output_labels)

        if self.input_labels:
            self.input_var.set(self.input_labels[0])
        if self.output_labels:
            self.output_var.set(self.output_labels[0])

    def _apply(self):
        input_map = {label: idx for idx, label in self.inputs}
        output_map = {label: idx for idx, label in self.outputs}

        in_label = self.input_var.get()
        out_label = self.output_var.get()

        if in_label not in input_map or out_label not in output_map:
            messagebox.showerror("Error", "Please select a valid input and output device.")
            return

        self.parent.input_device = input_map[in_label]
        self.parent.output_device = output_map[out_label]
        self.parent.current_input_label = in_label
        self.parent.current_output_label = out_label
        self.parent.sample_rate = int(self.rate_var.get())
        self.parent.tx_gain = float(self.gain_var.get())

        self.parent.set_status("Audio settings updated.")
        self.destroy()


# =========================================================
# DIAGNOSTICS WINDOW
# =========================================================
class DiagnosticsWindow(ctk.CTkToplevel):
    def __init__(self, parent):
        super().__init__(parent)
        self.parent = parent

        self.title("NEUROLOCK Diagnostics")
        self.geometry("860x560")
        self.configure(fg_color=BG)

        self.transient(parent)

        title = ctk.CTkLabel(self, text="Diagnostics", font=ctk.CTkFont(size=28, weight="bold"), text_color=TEXT)
        title.pack(pady=(20, 10))

        top = ctk.CTkFrame(self, fg_color=CARD, corner_radius=20, border_width=1, border_color=BORDER)
        top.pack(fill="x", padx=20, pady=10)

        ctk.CTkLabel(top, text="UART port", text_color=TEXT).pack(side="left", padx=(18, 8), pady=14)

        self.port_var = ctk.StringVar(value="")
        self.port_menu = ctk.CTkOptionMenu(top, values=[""], variable=self.port_var, width=180)
        self.port_menu.pack(side="left", padx=8)

        self.baud_var = ctk.StringVar(value="115200")
        self.baud_menu = ctk.CTkOptionMenu(top, values=["115200", "230400", "460800"], variable=self.baud_var, width=120)
        self.baud_menu.pack(side="left", padx=8)

        ctk.CTkButton(top, text="Refresh", width=110, fg_color=CARD_2, command=self.refresh_ports).pack(side="left", padx=8)
        ctk.CTkButton(top, text="Connect", width=110, fg_color=ACCENT, text_color="#07201C", command=self.connect_uart).pack(side="left", padx=8)
        ctk.CTkButton(top, text="Disconnect", width=110, fg_color="#23355E", command=self.disconnect_uart).pack(side="left", padx=8)

        self.log_box = ctk.CTkTextbox(self, fg_color="#071123", text_color=TEXT, corner_radius=18)
        self.log_box.pack(fill="both", expand=True, padx=20, pady=(10, 20))
        self.log_box.insert("end", "Diagnostics window ready.\n")
        self.log_box.configure(state="disabled")

        self.refresh_ports()

    def refresh_ports(self):
        ports = self.parent.serial_monitor.list_ports()
        if not ports:
            ports = ["No port"]
        self.port_menu.configure(values=ports)
        self.port_var.set(ports[0])

    def connect_uart(self):
        port = self.port_var.get()
        if port == "No port":
            return
        baud = int(self.baud_var.get())
        try:
            self.parent.serial_monitor.connect(port, baud)
        except Exception as e:
            messagebox.showerror("UART error", str(e))

    def disconnect_uart(self):
        self.parent.serial_monitor.disconnect()

    def append(self, line):
        self.log_box.configure(state="normal")
        self.log_box.insert("end", line + "\n")
        self.log_box.see("end")
        self.log_box.configure(state="disabled")


# =========================================================
# MAIN APP
# =========================================================
class NeuroLockAwakening(ctk.CTk):
    def __init__(self):
        super().__init__()

        ctk.set_appearance_mode("dark")
        ctk.set_default_color_theme("blue")

        self.title("NEUROLOCK | The Awakening")
        self.geometry("1600x900")
        self.configure(fg_color=BG)

        self.fullscreen = False
        self.bind("<F11>", self.toggle_fullscreen)
        self.bind("<Escape>", self.exit_fullscreen)

        # state
        self.audio = AudioBridge(status_callback=self.set_status)
        self.serial_monitor = SerialMonitor(
            line_callback=self.on_uart_line,
            status_callback=self.on_uart_status
        )

        self.input_device = None
        self.output_device = None
        self.current_input_label = None
        self.current_output_label = None
        self.sample_rate = 48000
        self.tx_gain = 0.65

        self.diagnostics_window = None
        self.orb_phase = 0.0
        self.mic_active = False

        self._build_ui()
        self._auto_select_devices()
        self._animate_orb()

    # -----------------------------------------------------
    # UI
    # -----------------------------------------------------
    def _build_ui(self):
        # outer padding
        root = ctk.CTkFrame(self, fg_color="transparent")
        root.pack(fill="both", expand=True, padx=18, pady=14)
        root.grid_rowconfigure(1, weight=1)
        root.grid_columnconfigure(0, weight=1)

        # header
        header = ctk.CTkFrame(root, fg_color="transparent")
        header.grid(row=0, column=0, sticky="ew", pady=(0, 14))
        header.grid_columnconfigure(1, weight=1)

        brand = ctk.CTkFrame(header, fg_color="transparent")
        brand.grid(row=0, column=0, sticky="w")

        ctk.CTkLabel(
            brand, text="neurolock.",
            font=ctk.CTkFont(size=38, weight="bold"),
            text_color=TEXT
        ).pack(anchor="w")
        ctk.CTkLabel(
            brand, text="The Awakening • Embedded voice intelligence",
            font=ctk.CTkFont(size=16),
            text_color=TEXT_SOFT
        ).pack(anchor="w")

        team = ctk.CTkFrame(header, fg_color="transparent")
        team.grid(row=0, column=2, sticky="e")

        ctk.CTkLabel(
            team, text="Salah × Ahmed",
            font=ctk.CTkFont(size=18, weight="bold"),
            text_color=TEXT
        ).pack(anchor="e")
        ctk.CTkLabel(
            team, text="ENSEEIHT • 2026",
            font=ctk.CTkFont(size=15),
            text_color=TEXT_SOFT
        ).pack(anchor="e")

        # main hero card
        hero = ctk.CTkFrame(
            root, fg_color=CARD, corner_radius=34,
            border_width=1, border_color=BORDER
        )
        hero.grid(row=1, column=0, sticky="nsew")
        hero.grid_rowconfigure(0, weight=1)
        hero.grid_columnconfigure(0, weight=1)
        hero.grid_columnconfigure(1, weight=1)

        # LEFT PANEL
        left = ctk.CTkFrame(hero, fg_color="transparent")
        left.grid(row=0, column=0, sticky="nsew", padx=(34, 18), pady=30)

        ctk.CTkLabel(
            left,
            text="AWAKENING PROTOCOL / 05",
            font=ctk.CTkFont(size=17, weight="bold"),
            text_color=ACCENT_2,
        ).pack(anchor="w", pady=(18, 16))

        ctk.CTkLabel(
            left,
            text="Your voice.",
            font=ctk.CTkFont(size=76, weight="bold"),
            text_color=TEXT,
        ).pack(anchor="w")

        ctk.CTkLabel(
            left,
            text="Your key.",
            font=ctk.CTkFont(size=76, weight="bold"),
            text_color=ACCENT,
        ).pack(anchor="w", pady=(0, 20))

        desc = (
            "Good morning, passenger.\n"
            "Activate the live voice link, move switch zero on the ZYBO,\n"
            "then speak your four-digit code in English.\n\n"
            "Recognition and spoken feedback are generated on the hardware."
        )
        ctk.CTkLabel(
            left,
            text=desc,
            justify="left",
            wraplength=560,
            font=ctk.CTkFont(size=18),
            text_color=TEXT_SOFT
        ).pack(anchor="w", pady=(0, 26))

        self.step1 = self._step(left, "1", "Choose microphone and audio output")
        self.step2 = self._step(left, "2", "Click “Activate microphone”")
        self.step3 = self._step(left, "3", "Toggle SW0 on the ZYBO")
        self.step4 = self._step(left, "4", "Speak the four digits clearly")

        bottom_left = ctk.CTkFrame(left, fg_color="transparent")
        bottom_left.pack(side="bottom", anchor="w", pady=(20, 8))

        ctk.CTkLabel(
            bottom_left,
            text="Microphone  →  Analog audio  →  ZYBO",
            font=ctk.CTkFont(size=18, weight="bold"),
            text_color=ACCENT
        ).pack(anchor="w")

        ctk.CTkLabel(
            bottom_left,
            text="Live audio only • No recording • The board decides and speaks",
            font=ctk.CTkFont(size=14),
            text_color=TEXT_DIM
        ).pack(anchor="w", pady=(6, 0))

        # RIGHT PANEL
        right = ctk.CTkFrame(hero, fg_color="transparent")
        right.grid(row=0, column=1, sticky="nsew", padx=(18, 34), pady=30)
        right.grid_rowconfigure(0, weight=1)
        right.grid_rowconfigure(1, weight=0)
        right.grid_columnconfigure(0, weight=1)

        orb_wrap = ctk.CTkFrame(right, fg_color="transparent")
        orb_wrap.grid(row=0, column=0, sticky="nsew")
        orb_wrap.grid_rowconfigure(0, weight=1)
        orb_wrap.grid_columnconfigure(0, weight=1)

        self.orb_canvas = tk.Canvas(
            orb_wrap,
            width=520,
            height=420,
            bg=CARD,
            highlightthickness=0,
            bd=0
        )
        self.orb_canvas.grid(row=0, column=0, sticky="n")
        self._draw_orb(active=False)

        self.mode_label = ctk.CTkLabel(
            right,
            text="READY TO SPEAK",
            font=ctk.CTkFont(size=24, weight="bold"),
            text_color=ACCENT_2,
        )
        self.mode_label.grid(row=1, column=0, pady=(0, 8))

        self.signal_line = ctk.CTkProgressBar(
            right, height=6, corner_radius=8, progress_color=ACCENT
        )
        self.signal_line.grid(row=2, column=0, sticky="ew", padx=80, pady=(0, 26))
        self.signal_line.set(0.55)

        btn_row = ctk.CTkFrame(right, fg_color="transparent")
        btn_row.grid(row=3, column=0, pady=(0, 12))

        self.mic_btn = ctk.CTkButton(
            btn_row,
            text="Activate microphone",
            width=320,
            height=64,
            corner_radius=18,
            fg_color=ACCENT,
            hover_color="#7CF7DE",
            text_color="#041B16",
            font=ctk.CTkFont(size=24, weight="bold"),
            command=self.toggle_mic
        )
        self.mic_btn.pack(pady=(0, 12))

        small_row = ctk.CTkFrame(btn_row, fg_color="transparent")
        small_row.pack()

        self.settings_btn = ctk.CTkButton(
            small_row, text="Settings",
            width=130, height=44, corner_radius=14,
            fg_color=CARD_2, hover_color="#182B52",
            command=self.open_settings
        )
        self.settings_btn.pack(side="left", padx=8)

        self.diag_btn = ctk.CTkButton(
            small_row, text="Diagnostics",
            width=130, height=44, corner_radius=14,
            fg_color=CARD_2, hover_color="#182B52",
            command=self.open_diagnostics
        )
        self.diag_btn.pack(side="left", padx=8)

        self.full_btn = ctk.CTkButton(
            small_row, text="Full screen",
            width=130, height=44, corner_radius=14,
            fg_color=CARD_2, hover_color="#182B52",
            command=lambda: self.toggle_fullscreen(None)
        )
        self.full_btn.pack(side="left", padx=8)

        self.status_label = ctk.CTkLabel(
            right,
            text="Awaiting configuration.",
            font=ctk.CTkFont(size=16),
            text_color=TEXT_SOFT,
        )
        self.status_label.grid(row=4, column=0, pady=(10, 6))

        footer = ctk.CTkFrame(root, fg_color="transparent")
        footer.grid(row=2, column=0, sticky="ew", pady=(12, 0))
        footer.grid_columnconfigure(1, weight=1)

        self.footer_left = ctk.CTkLabel(
            footer,
            text="Audio capture only • Recognition on Zynq hardware",
            font=ctk.CTkFont(size=14),
            text_color=TEXT_DIM
        )
        self.footer_left.grid(row=0, column=0, sticky="w")

        self.footer_center = ctk.CTkLabel(
            footer,
            text="SW0 • Physical trigger",
            font=ctk.CTkFont(size=14),
            text_color=TEXT_DIM
        )
        self.footer_center.grid(row=0, column=1)

        self.footer_right = ctk.CTkLabel(
            footer,
            text="NEUROLOCK — The Awakening",
            font=ctk.CTkFont(size=14),
            text_color=TEXT_DIM
        )
        self.footer_right.grid(row=0, column=2, sticky="e")

    def _step(self, parent, num, text):
        row = ctk.CTkFrame(parent, fg_color="transparent")
        row.pack(anchor="w", pady=7)

        bubble = ctk.CTkLabel(
            row,
            text=num,
            width=36,
            height=36,
            corner_radius=18,
            fg_color="#1A2750",
            text_color=TEXT,
            font=ctk.CTkFont(size=18, weight="bold")
        )
        bubble.pack(side="left", padx=(0, 14))

        label = ctk.CTkLabel(
            row,
            text=text,
            text_color=TEXT,
            font=ctk.CTkFont(size=17)
        )
        label.pack(side="left")

        return label

    # -----------------------------------------------------
    # Orb drawing / animation
    # -----------------------------------------------------
    def _draw_orb(self, active=False):
        c = self.orb_canvas
        c.delete("all")

        w = int(c["width"])
        h = int(c["height"])
        cx = w // 2
        cy = h // 2 - 10

        pulse = 8 * math.sin(self.orb_phase)
        core_r = 80 + pulse
        ring1 = 108 + pulse
        ring2 = 134 + pulse

        glow = "#1A3552"
        ring_color = ACCENT if active else "#6B5EDB"
        icon_color = ACCENT if active else "#C7BBFF"

        # shadow glow
        c.create_oval(cx-150, cy-150, cx+150, cy+150, fill=glow, outline="", stipple="gray50")
        c.create_oval(cx-120, cy-120, cx+120, cy+120, fill="#11203C", outline="")

        # rings
        c.create_oval(cx-ring2, cy-ring2, cx+ring2, cy+ring2, outline="#172C50", width=2)
        c.create_oval(cx-ring1, cy-ring1, cx+ring1, cy+ring1, outline=ring_color, width=3)
        c.create_oval(cx-core_r, cy-core_r, cx+core_r, cy+core_r, outline="#304772", width=2, fill="#121D36")

        # mic icon
        c.create_oval(cx-18, cy-42, cx+18, cy+18, outline=icon_color, width=4)
        c.create_line(cx, cy+18, cx, cy+54, fill=icon_color, width=4)
        c.create_arc(cx-36, cy-2, cx+36, cy+48, start=180, extent=180, style="arc", outline=icon_color, width=4)
        c.create_line(cx-24, cy+54, cx+24, cy+54, fill=icon_color, width=4)

    def _animate_orb(self):
        self.orb_phase += 0.10
        self._draw_orb(active=self.mic_active)
        self.after(60, self._animate_orb)

    # -----------------------------------------------------
    # Audio logic
    # -----------------------------------------------------
    def _auto_select_devices(self):
        try:
            inputs = self.audio.list_input_devices()
            outputs = self.audio.list_output_devices()

            if inputs:
                self.input_device, self.current_input_label = inputs[0]
            if outputs:
                self.output_device, self.current_output_label = outputs[0]

            if self.input_device is not None and self.output_device is not None:
                self.set_status("Default audio devices selected. You can start or open Settings.")
            else:
                self.set_status("No valid audio devices found.")
        except Exception as e:
            self.set_status(f"Audio device error: {e}")

    def toggle_mic(self):
        if self.mic_active:
            self.stop_mic()
        else:
            self.start_mic()

    def start_mic(self):
        if self.input_device is None or self.output_device is None:
            messagebox.showwarning("Audio devices", "Please open Settings and choose a microphone and an output device.")
            return

        try:
            self.audio.set_config(
                input_device=self.input_device,
                output_device=self.output_device,
                samplerate=self.sample_rate,
                gain=self.tx_gain,
                blocksize=1024
            )
            self.audio.start()
            self.mic_active = True
            self.mode_label.configure(text="LIVE VOICE LINK ACTIVE", text_color=ACCENT)
            self.mic_btn.configure(text="Stop microphone", fg_color="#FF7D94", hover_color="#FF93A6", text_color="#2B0710")
            self.set_status("Live microphone transmission is active. Toggle SW0 on the ZYBO, then speak.")
        except Exception as e:
            messagebox.showerror("Audio error", str(e))
            self.set_status("Unable to activate microphone.")

    def stop_mic(self):
        self.audio.stop()
        self.mic_active = False
        self.mode_label.configure(text="READY TO SPEAK", text_color=ACCENT_2)
        self.mic_btn.configure(text="Activate microphone", fg_color=ACCENT, hover_color="#7CF7DE", text_color="#041B16")
        self.set_status("Microphone transmission stopped.")

    # -----------------------------------------------------
    # Status / UART
    # -----------------------------------------------------
    def set_status(self, msg):
        self.after(0, lambda: self.status_label.configure(text=msg))

    def on_uart_status(self, msg):
        self.after(0, lambda: self.status_label.configure(text=msg))
        if self.diagnostics_window and self.diagnostics_window.winfo_exists():
            self.after(0, lambda: self.diagnostics_window.append("[STATUS] " + msg))

    def on_uart_line(self, line):
        if self.diagnostics_window and self.diagnostics_window.winfo_exists():
            self.after(0, lambda: self.diagnostics_window.append(line))

    # -----------------------------------------------------
    # Popups
    # -----------------------------------------------------
    def open_settings(self):
        SettingsWindow(self)

    def open_diagnostics(self):
        if self.diagnostics_window and self.diagnostics_window.winfo_exists():
            self.diagnostics_window.lift()
            return
        self.diagnostics_window = DiagnosticsWindow(self)

    # -----------------------------------------------------
    # Fullscreen
    # -----------------------------------------------------
    def toggle_fullscreen(self, event=None):
        self.fullscreen = not self.fullscreen
        self.attributes("-fullscreen", self.fullscreen)

    def exit_fullscreen(self, event=None):
        self.fullscreen = False
        self.attributes("-fullscreen", False)

    # -----------------------------------------------------
    # Exit
    # -----------------------------------------------------
    def destroy(self):
        try:
            self.audio.stop()
        except Exception:
            pass
        try:
            self.serial_monitor.disconnect()
        except Exception:
            pass
        super().destroy()


if __name__ == "__main__":
    app = NeuroLockAwakening()
    app.mainloop()