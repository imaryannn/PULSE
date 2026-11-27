#!/usr/bin/env python3
"""Editable, deterministic Pulse product film. Render with Pillow, NumPy, OpenCV and FFmpeg."""
import argparse
import json
import math
import subprocess
import tempfile
from functools import lru_cache
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / "launch-video"
WEB = ROOT / "website"
MEDIA = WEB / "public/media"
BG = (13, 12, 11)
PAPER = (245, 237, 228)
ORANGE = (255, 92, 40)
MUTED = (171, 159, 148)
FPS = 60
DURATION = 30
RESOLUTION = {"landscape": (1920, 1080), "vertical": (1080, 1920)}
SW, SH = 882, 574  # Same 1470:956 logical screen as the website.
SCREEN = (69, 18)
CAMERA_HEIGHT = 19
CAMERA_WIDTH = round(SW * 179 / 1470)
DEVICE = (1020, 622)
DEVICE_SAMPLE = 2
SCREEN_PIXELS = (SW * DEVICE_SAMPLE, SH * DEVICE_SAMPLE)
SOUNDTRACK = HERE / "assets/signal-after-dark-beats.wav"
SCORE = json.loads((HERE / "assets/signal-after-dark-beats.json").read_text())
CHAPTER_BEATS = (0, 8, 19, 30, 39, 49)
LYRICS = SCORE["cues"]


def clamp(x):
    return min(1.0, max(0.0, x))


def ease(x):
    x = clamp(x)
    return x * x * (3 - 2 * x)


def remap(t, a, b):
    return ease((t - a) / (b - a))


def mix(a, b, f):
    return a + (b - a) * f


def rgb(a, b, f):
    return tuple(round(mix(x, y, f)) for x, y in zip(a, b))


def device_pixels(*coordinates):
    return tuple(round(coordinate * DEVICE_SAMPLE) for coordinate in coordinates)


@lru_cache(maxsize=384)
def font(size, mono=False):
    face = "/System/Library/Fonts/Menlo.ttc" if mono else HERE / "assets/BarlowCondensed-ExtraBold.ttf"
    return ImageFont.truetype(str(face), max(1, round(size)))


def extract_audio(path):
    result = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-map", "0:a:0",
         "-ac", "2", "-ar", "48000", "-f", "f32le", "-"],
        check=True, capture_output=True,
    )
    return np.frombuffer(result.stdout, dtype="<f4").reshape(-1, 2)


class Sound:
    def __init__(self, path):
        self.original = extract_audio(path)
        if len(self.original) < DURATION * 48000:
            raise ValueError("The soundtrack must cover the full 30-second film continuously.")
        self.original = self.original[:DURATION * 48000]
        self.length = len(self.original) / 48000
        self.is_original_score = path.resolve() == SOUNDTRACK.resolve()
        self.finale_hit = SCORE["finale_offset"] if self.is_original_score else 29.05
        mono = self.original.mean(axis=1)
        self.hop = 240
        fft = 2048
        windows = np.lib.stride_tricks.sliding_window_view(np.pad(mono, fft//2), fft)[::self.hop]
        spec = np.abs(np.fft.rfft(windows * np.hanning(fft)))
        freq = np.fft.rfftfreq(fft, 1/48000)
        flux = np.maximum(0, np.diff(np.log1p(spec*4), axis=0))
        onset = .75 * flux[:, (freq>=35)&(freq<210)].mean(axis=1)
        onset += .25 * flux[:, (freq>=210)&(freq<7000)].mean(axis=1)
        self.onsets = np.r_[0, onset]
        self.onsets /= max(.01, np.quantile(self.onsets, .98))
        corr = np.correlate(onset - onset.mean(), onset - onset.mean(), "full")[len(onset)-1:]
        candidates = range(90, min(145, len(corr)))
        lag = max(candidates, key=lambda i: corr[i])
        trial_periods = np.arange(lag/200 - .009, lag/200 + .009, .0005)
        score = (-1, .575, .26)
        for period in trial_periods:
            for offset in np.arange(0, period, .005):
                marks = np.arange(offset, self.length, period)
                strength = np.interp(marks*200, np.arange(len(self.onsets)), self.onsets).mean()
                if strength > score[0]:
                    score = (strength, period, offset)
        self.detected_bpm = 60 / score[1]
        if self.is_original_score:
            self.period = 60 / SCORE["bpm"]
            self.offset = 0.0
        else:
            self.period = score[1]
            self.offset = score[2]
        # Snap each visual chapter to the nearest beat. The original soundtrack also carries its authored grid.
        self.cuts = [0, *(self.nearest_beat(beat * 60 / SCORE["bpm"])
                          for beat in CHAPTER_BEATS[1:]), DURATION]
        bin_edges = [20, 65, 210, 520, 2000, 6000, 20000]
        env = np.stack([
            np.sqrt(np.mean(spec[:, (freq>=lo)&(freq<hi)]**2, axis=1))
            for lo,hi in zip(bin_edges, bin_edges[1:])
        ], axis=1)
        env = np.clip(.58 * env / np.maximum(.1, np.quantile(env,.96,axis=0)), 0, 1)
        energy = np.sqrt(np.mean(windows**2, axis=1))
        self.bands = np.column_stack((env, np.clip(self.onsets*.24,0,1),
                                     np.clip(energy / max(.001,np.quantile(energy,.97))*.65,0,1)))
        drive = .31 + .48*self.bands[:,7] + .62*self.bands[:,3]
        self.glow_phase = 1.28 + np.cumsum(drive)/200

    def beat(self, index):
        return self.offset + index * self.period

    def nearest_beat(self, time):
        return self.beat(round((time-self.offset)/self.period))

    def frame(self, time):
        sample = min(len(self.bands)-1, round(time*200))
        state = self.bands[sample]
        beat_phase = (time-self.offset) % self.period
        pulse = .72 * math.exp(-beat_phase/.075)
        return time, state, min(1, pulse + .28*float(self.onsets[sample])), self.glow_phase[sample]

    def write_audio(self, file):
        audio = self.original.copy()
        if not self.is_original_score:
            # Protect the edit for a replacement track. The Pulse score already contains its written ending.
            tail = int(.24*48000)
            audio[-tail:] *= np.linspace(1,0,tail)[:,None]
        file.write_bytes(audio.astype("<f4").tobytes())


def load_asset(name, size=None):
    image = Image.open(MEDIA / name).convert("RGBA")
    return ImageOps.fit(image, size, Image.Resampling.LANCZOS) if size else image


MARK = load_asset("pulse-logo.png")
COVER = Image.open(HERE / "assets/signal-after-dark.png").convert("RGBA")
WALL = load_asset("feedback.webp")
SCREEN_WALL = ImageOps.fit(WALL, device_pixels(SW + 36, SH), Image.Resampling.LANCZOS)
SCREEN_WALL = SCREEN_WALL.crop(device_pixels(18, 0, 18 + SW, SH))
WORK_WALL = ImageOps.fit(WALL, device_pixels(344, 221), Image.Resampling.LANCZOS,
                         centering=(.72, .5))
# Share the website’s original launcher artwork on a translucent shelf.
DOCK_PLATE = Image.new("RGBA", device_pixels(619, 32))
ImageDraw.Draw(DOCK_PLATE).rounded_rectangle(
    (0, 0, DOCK_PLATE.width - 1, DOCK_PLATE.height - 1), 10 * DEVICE_SAMPLE,
    fill=(119, 115, 113, 138), outline=(215, 210, 202, 105), width=DEVICE_SAMPLE)
DOCK_PLATE.alpha_composite(
    load_asset("preview-dock.png").resize(DOCK_PLATE.size, Image.Resampling.LANCZOS))


class Glow:
    """Vectorized port of PulseEffects.metal with the native edge falloff and band inputs."""
    def __init__(self):
        self.w, self.h = 392, 255
        y, x = np.mgrid[:self.h,:self.w] + .5
        x, y = x/self.w,y/self.h
        dist = np.minimum(np.minimum(x,1-x)*1470,np.minimum(y,1-y)*956)
        self.mask = dist < 95
        self.d = dist[self.mask]
        self.a = np.arctan2(2*y[self.mask]-1,2*x[self.mask]-1)
        self.top_gain = .68 + .32*self.smooth(0, 65, y[self.mask]*956)

    @staticmethod
    def smooth(lo,hi,x):
        s=np.clip((x-lo)/(hi-lo),0,1)
        return s*s*(3-2*s)

    def draw(self, phase, signal):
        d,a = self.d,self.a
        sub,bass,_,mids,high,treble,beat,energy = signal
        spread=47*(.21+.53*.55+sub*.14)
        bloom=np.exp2(-2.8*d/spread)
        diffusion=np.exp2(-2.5*d/(spread*2.65))
        falloff=1-self.smooth(.65,1,d/(47*(1.1+1.65*.55)))
        fold=np.sin(a*3+phase*.37)*(.32+.64*mids)
        pool=.5+.5*np.cos(a*3-phase*.82+fold)
        pulse=self.smooth(.02,.82,.45*sub+.55*bass)
        veil=np.exp2(-3*np.abs(d-spread*(.38+.66*pool+.5*pulse))/spread)
        ripple=(.5+.5*np.cos(4*a-phase*.76+fold-d/spread))**4
        drift=.5+.5*np.sin(a+.92*np.sin(a*2-phase*.24)+phase*.18)
        colour=mix(np.array(ORANGE),np.array(PAPER),self.smooth(.07,.95,drift)[:,None])
        hot=.075*high*bloom
        colour=mix(colour,255,hot[:,None])
        activity=min(1,energy*1.62+bass*.38+beat*.23)
        alpha=((.65+.27*pulse)*bloom+.31*diffusion+veil*.45+ripple*treble*.16*diffusion)
        alpha=np.clip(alpha*falloff*(.2+.8*pool)*activity*.75*.88*.99*self.top_gain,0,1)
        pixels=np.zeros((self.h,self.w,4),dtype=np.uint8)
        pixels[self.mask]=np.column_stack((colour,alpha*255)).astype(np.uint8)
        return Image.fromarray(pixels).resize(SCREEN_PIXELS, Image.Resampling.BILINEAR)


GLOW = Glow()
MENU_BAR_BACKDROP = Image.new("RGBA", device_pixels(SW, CAMERA_HEIGHT), (28, 28, 29, 206))
SCREEN_TINTS = {lyrics: Image.new("RGBA", SCREEN_PIXELS, (17, 12, 13, opacity))
                for lyrics, opacity in ((True, 43), (False, 77))}
SCREEN_MASK = Image.new("L", SCREEN_PIXELS)
ImageDraw.Draw(SCREEN_MASK).rounded_rectangle(
    (0, 0, SCREEN_PIXELS[0] - 1, SCREEN_PIXELS[1] - 1), 7 * DEVICE_SAMPLE, fill=255)


def line_text(draw, xy, words, size, fill=PAPER, mono=False):
    draw.text(xy, words, fill=fill, font=font(size,mono), anchor="lt")


@lru_cache(maxsize=128)
def ui_font(size, weight="Regular", mono=False):
    name = "SFNSMono.ttf" if mono else "SFNS.ttf"
    face = ImageFont.truetype(f"/System/Library/Fonts/{name}", max(1, round(size)))
    if not mono:
        face.set_variation_by_name(weight)
    return face


@lru_cache(maxsize=4)
def menu_bar(work):
    # Draw at 2x so the menubar remains clean under the camera push.
    width, height = device_pixels(SW, CAMERA_HEIGHT)
    bar = Image.new("RGBA", (width, height))
    d = ImageDraw.Draw(bar)
    white = (239, 239, 241)
    normal, bold = ui_font(17),ui_font(17,"Semibold")
    d.text((24, 18),"\uf8ff", font=ui_font(22),fill=white,anchor="lm")
    x=57
    for i,label in enumerate((["Finder","Editor","Safari","Notes"][work+1],
                              "File","Edit","View","Go","Window","Help")):
        face=bold if i==0 else normal
        d.text((x,18),label,font=face,fill=white,anchor="lm")
        x+=round(face.getlength(label))+21

    right=width-20
    stamp="Fri Nov 27   9:41 AM"
    d.text((right,18),stamp,font=normal,fill=white,anchor="rm")
    x=right-round(normal.getlength(stamp))-21
    for y in (12,23):
        d.rounded_rectangle((x-16,y-3,x,y+3),3,outline=white,width=1)
    d.ellipse((x-8,9,x-2,15),fill=white)
    d.ellipse((x-15,20,x-9,26),fill=white)
    x-=37
    for r in (10,7,4):
        d.arc((x-r,23-r,x+r,23+r),220,320,fill=white,width=2)
    d.ellipse((x-1,22,x+1,24),fill=white)
    x-=40
    d.rounded_rectangle((x-12,13,x+12,24),2,outline=white,width=1)
    d.rounded_rectangle((x-10,15,x+8,22),1,fill=white)
    d.line((x+14,16,x+14,21),fill=white,width=2)
    x-=42
    d.line([(x-10,19),(x-6,19),(x-3,12),(x,25),(x+4,11),(x+7,19),(x+11,19)],
           fill=white,width=2,joint="curve")
    return bar


def desktop(t, local, features, notch, work, lyrics, intensity, track_title,
            artist, phase, cues, cover, track_length):
    screen = SCREEN_WALL.copy()
    screen.alpha_composite(SCREEN_TINTS[lyrics])
    if work >= 0:
        work_window(screen, work, t)
    # Keep the glow over the tinted backdrop and under the menu bar glyphs.
    screen.alpha_composite(MENU_BAR_BACKDROP)
    screen.alpha_composite(GLOW.draw(phase,features*intensity))
    screen.alpha_composite(menu_bar(work))
    d = ImageDraw.Draw(screen)
    camera_x=(SW-CAMERA_WIDTH)//2
    d.rounded_rectangle(device_pixels(camera_x,-6,camera_x+CAMERA_WIDTH-1,CAMERA_HEIGHT+1),
                        6 * DEVICE_SAMPLE,fill="#000")
    d.ellipse(device_pixels(SW//2-2,7,SW//2+2,11),fill="#181a1c")
    screen.alpha_composite(DOCK_PLATE,((screen.width-DOCK_PLATE.width)//2,(SH-34)*DEVICE_SAMPLE))
    if lyrics and cues:
        cue = next(((line, times) for line, times in reversed(cues) if times[0]-.12 <= local <= times[-1]+.55), None)
        if cue is not None:
            cue_line(screen,*cue,local,SH-94)
    if notch>.01:
        draw_notch(screen,notch,local,features,track_title,artist,cover,track_length)
    return screen


def cue_line(screen, text, marks, local, y):
    d=ImageDraw.Draw(screen,"RGBA")
    words=text.split()
    styles=[font((38 if i==len(words)-1 else 30)*DEVICE_SAMPLE) for i in range(len(words))]
    strings=[word.upper() if i==len(words)-1 else word for i,word in enumerate(words)]
    widths=[f.getlength(word) for f,word in zip(styles,strings)]
    gap=6*DEVICE_SAMPLE
    x=(screen.width-sum(widths)-(len(words)-1)*gap)/2
    for word,face,w,at in zip(strings,styles,widths,marks):
        progress=remap(local,at,at+.135)
        dy=(1-progress)*2.5
        d.text((x+DEVICE_SAMPLE,(y+dy+2)*DEVICE_SAMPLE),word,font=face,fill=(0,0,0,235),anchor="ls")
        d.text((x,(y+dy)*DEVICE_SAMPLE),word,font=face,fill=rgb((119,114,110),PAPER,progress),anchor="ls")
        x += w+gap


def notch_outline(w,h,neck,radius):
    """Cubic shoulders and rounded lower corners from the native NotchFace path."""
    left=(w-neck)/2
    right=w-left
    path=[(left-5,4)]

    def curve(c1,c2,end):
        start=path[-1]
        for i in range(1,9):
            t=i/8
            path.append(tuple((1-t)**3*a+3*(1-t)**2*t*b+3*(1-t)*t*t*c+t**3*d
                              for a,b,c,d in zip(start,c1,c2,end)))

    curve((left-2,4),(left,2),(left,0))
    path.append((right,0))
    curve((right,2),(right+2,4),(right+5,4))
    path.append((w-8,4))
    curve((w-3,4),(w,7),(w,12))
    path.append((w,h-radius))
    curve((w,h-radius*.39),(w-radius*.39,h),(w-radius,h))
    path.append((radius,h))
    curve((radius*.39,h),(0,h-radius*.39),(0,h-radius))
    path.append((0,12))
    curve((0,7),(3,4),(8,4))
    return path


def draw_notch(screen,p,local,signal,title,artist,cover,track_length):
    """Render a stable-width camera neck with the native expanding body beneath it."""
    w,h=round(mix(213,326,p)),round(mix(39,132,p))
    scale=2
    panel=Image.new("RGBA",(w*scale,h*scale))
    d=ImageDraw.Draw(panel)
    xy=lambda x,y:(round(x*scale),round(y*scale))
    box=lambda x0,y0,x1,y1:(*xy(x0,y0),*xy(x1,y1))
    d.polygon([xy(x,y) for x,y in notch_outline(w,h,180,mix(12,19,p))],fill="#000")
    pad, top, side=mix(10,16,p),mix(9,14,p),mix(23,40,p)
    size=round(side*scale)
    artwork=ImageOps.fit(cover,(size,size),Image.Resampling.LANCZOS)
    mask=Image.new("L",(size,size))
    ImageDraw.Draw(mask).rounded_rectangle((0,0,size-1,size-1),round(mix(5,8,p)*scale),fill=255)
    artwork.putalpha(mask)
    panel.alpha_composite(artwork,xy(pad,top))
    title_font=ui_font(mix(11,14,p)*scale,"Semibold")
    artist_font=ui_font(mix(9,11,p)*scale)
    name_x=pad+side+mix(8,12,p)
    title_limit=(w-name_x-pad-38)*scale
    while title_font.getlength(title)>title_limit and len(title)>3:
        title=title.rstrip("…")[:-1]+"…"
    d.text(xy(name_x,top+mix(1,6,p)),title,font=title_font,fill="#fff",anchor="lt")
    d.text(xy(name_x,top+mix(12,25,p)),artist,font=artist_font,fill="#b8b8b8",anchor="lt")
    accent=(181,207,230)
    for i,level in enumerate(signal[:6]):
        bar=2+mix(12,19,p)*math.sqrt(level)
        x=w-pad-26+4.3*i
        d.rounded_rectangle(box(x,top+side/2-bar/2,x+2.65,top+side/2+bar/2),
                            3,fill=rgb((94,111,137),accent,level))
    if p>.8:
        y=mix(40,69,p)
        d.rounded_rectangle(box(pad,y,w-pad,y+3),3,fill="#363638")
        d.rounded_rectangle(box(pad,y,pad+(w-2*pad)*clamp(local/track_length),y+3),3,fill=accent)
        clock=ui_font(10*scale,mono=True)
        d.text(xy(pad,h-32),f"0:{int(local):02d}",font=clock,fill="#bcbcbc",anchor="lt")
        d.text(xy(w-pad,h-32),f"−0:{max(0,int(track_length-local)):02d}",font=clock,fill="#bcbcbc",anchor="rt")
        center = w/2
        for direction,x in [(-1,center-43),(1,center+43)]:
            y=h-26
            d.polygon([xy(x+4*direction,y),xy(x-4*direction,y-5),xy(x-4*direction,y+5)],fill="#fff")
            d.line([xy(x+6*direction,y-5),xy(x+6*direction,y+5)],fill="#fff",width=3)
        for x in (center-4,center+2):
            d.rounded_rectangle(box(x,h-31,x+2.5,h-21),2,fill="#fff")
    pixel_width,pixel_height=round(w*screen.width/1470),round(h*screen.height/956)
    if p<.34:
        panel.putalpha(panel.getchannel("A").point(lambda alpha:round(alpha*min(1,p*3))))
    panel=panel.resize((pixel_width,pixel_height),Image.Resampling.LANCZOS)
    screen.alpha_composite(panel,((screen.width-pixel_width)//2,CAMERA_HEIGHT*DEVICE_SAMPLE))


def work_window(screen,work,t):
    d=ImageDraw.Draw(screen,"RGBA")
    x,y,w,h=(81,72,590,318) if work != 1 else (150,67,604,324)
    def text_at(px, py, label, size, color, mono=False):
        line_text(d, device_pixels(px, py), label, size * DEVICE_SAMPLE, color, mono)

    d.rounded_rectangle(device_pixels(x+2,y+7,x+w+3,y+h+8),11*DEVICE_SAMPLE,fill=(0,0,0,140))
    fill=(30,28,30) if work==0 else (231,220,201)
    d.rounded_rectangle(device_pixels(x,y,x+w,y+h),10*DEVICE_SAMPLE,fill=fill,
                        outline=(124,111,107),width=DEVICE_SAMPLE)
    d.rounded_rectangle(device_pixels(x,y,x+w,y+38),9*DEVICE_SAMPLE,fill=(42,37,36))
    d.rectangle(device_pixels(x,y+26,x+w,y+38),fill=(42,37,36))
    for i,c in enumerate(["#ef625b","#f3ba55","#7db568"]):
        d.ellipse(device_pixels(x+15+14*i,y+14,x+23+14*i,y+22),fill=c)
    title=["Studio.swift","Field Journal","Quick Note"][work]
    d.text(device_pixels(x+w/2,y+18),title,font=ui_font(14*DEVICE_SAMPLE,"Semibold"),
           fill=PAPER,anchor="mm")
    if work==0:
        rows=[("import SwiftUI","#d97eb0"),("", "#eeeeee"),
              ("struct Studio: View {","#e2d2bd"),("    var body: some View {","#d97eb0"),
              ('        Text("After hours")',"#e7ad79"),("    }","#e2d2bd"),("}","#e2d2bd")]
        for i,(row,c) in enumerate(rows):
            text_at(x+24,y+62+i*28,f"{i+1:>2}  {row}",16,c,True)
        cursor=(int(t*4)%2) * 255
        d.line(device_pixels(x+279,y+178,x+279,y+191),fill=(255,185,158,cursor),width=2*DEVICE_SAMPLE)
    elif work==1:
        screen.alpha_composite(WORK_WALL,device_pixels(x+21,y+56))
        text_at(x+381,y+75,"FIELD JOURNAL",22,(78,59,51))
        text_at(x+381,y+126,"AFTER",51,(38,28,25))
        text_at(x+381,y+168,"THE SHOW",51,(38,28,25))
        text_at(x+382,y+238,"The room goes quiet.",17,(90,64,54))
    else:
        text_at(x+26,y+65,"ON MY MIND",34,(41,34,28))
        note="Leave the music on."
        amount=min(len(note),int(max(0,t-24.2)*17)+1)
        text_at(x+27,y+129,note[:amount]+("|" if int(t*4)%2 else ""),22,(67,57,47))
        for i in range(4):
            d.line(device_pixels(x+28,y+163+i*27,x+w-23,y+163+i*27),
                   fill=(149,130,115,112),width=DEVICE_SAMPLE)


def device_frame(screen, rim):
    image=Image.new("RGBA",device_pixels(*DEVICE))
    d=ImageDraw.Draw(image)
    d.rounded_rectangle(device_pixels(60,9,960,602),19*DEVICE_SAMPLE,fill=(8,8,9),
                        outline=rgb((68,63,60),ORANGE,.35*rim),width=2*DEVICE_SAMPLE)
    d.rounded_rectangle(device_pixels(64,12,956,596),15*DEVICE_SAMPLE,
                        outline=(31,31,31),width=DEVICE_SAMPLE)
    screen.putalpha(SCREEN_MASK)
    image.alpha_composite(screen,device_pixels(*SCREEN))
    d=ImageDraw.Draw(image)
    d.polygon([device_pixels(x,y) for x,y in [(1,602),(1019,602),(1009,606),(981,614),(38,614),(11,608)]],
              fill=(39,37,35))
    d.line(device_pixels(1,602,1019,602),fill=rgb((151,145,140),ORANGE,.14*rim),width=DEVICE_SAMPLE)
    d.line(device_pixels(5,603,1015,603),fill=(102,98,94),width=DEVICE_SAMPLE)
    d.line(device_pixels(19,606,1001,606),fill=(76,72,68),width=DEVICE_SAMPLE)
    d.line(device_pixels(41,610,979,610),fill=(53,50,47),width=DEVICE_SAMPLE)
    d.rounded_rectangle(device_pixels(446,601,575,605),2*DEVICE_SAMPLE,fill=(71,63,62))
    return image


def place_device(canvas, device, center, width, tilt):
    """Project the same model through an animated four-corner camera transform."""
    cx,cy=center
    w=width
    h=w*DEVICE[1]/DEVICE[0]
    skew=tilt*w
    rise=tilt*h*.32
    target=np.float32([(cx-w/2+skew,cy-h/2+rise),(cx+w/2-skew*.20,cy-h/2-rise),
                       (cx+w/2+skew*.25,cy+h/2+rise),(cx-w/2-skew*.30,cy+h/2-rise)])
    x0=max(0,int(np.floor(target[:,0].min())))
    y0=max(0,int(np.floor(target[:,1].min())))
    x1=min(canvas.width,int(np.ceil(target[:,0].max()+1)))
    y1=min(canvas.height,int(np.ceil(target[:,1].max()+1)))
    if x1<=x0 or y1<=y0: return
    px,py=device.width-1,device.height-1
    matrix=cv2.getPerspectiveTransform(np.float32([(0,0),(px,0),(px,py),(0,py)]),
                                       target-np.float32([x0,y0]))
    patch=cv2.warpPerspective(np.asarray(device),matrix,(x1-x0,y1-y0),flags=cv2.INTER_CUBIC)
    canvas.alpha_composite(Image.fromarray(patch),(x0,y0))


def kinetic(canvas,text,at,xy,size,colour=PAPER,tracking=0, direction=1):
    if at<-.04: return
    face=font(size)
    length=sum(face.getlength(c) for c in text)+tracking*max(0,len(text)-1)
    plate=Image.new("RGBA",(math.ceil(length+size*.36),math.ceil(size*1.2)))
    d=ImageDraw.Draw(plate)
    x=float(size*.15)
    for i,c in enumerate(text):
        e=ease((at-i*.016)/.23)
        if e>0:
            baseline=size*.96 + (1-e)*direction*size*.62
            d.text((x,baseline),c,font=face,fill=colour,anchor="ls")
        x+=face.getlength(c)+tracking
    # The original line box masks the vertical entrance.
    band=(0,round(size*.16),plate.width,round(size*1.00))
    strip=plate.crop(band)
    canvas.alpha_composite(strip,(round(xy[0]-size*.15),round(xy[1])))


def title(canvas, lines, elapsed, x, y, size, gap=.75):
    for i,(text,color) in enumerate(lines):
        kinetic(canvas,text,elapsed-i*.13,(x,y+i*size*max(gap,.85)),size,color,direction=1 if i%2==0 else -1)


def fit_size(lines, width, proposed):
    size=proposed
    longest=max(font(size).getlength(text) for text,_ in lines)
    if longest>width:
        size*=width/longest
    return size


def waveform(canvas,cx,cy,w,h,signal,amount,t):
    d=ImageDraw.Draw(canvas)
    count=45
    f=np.interp(np.linspace(0,7,count),np.arange(8),signal)
    for i,strength in enumerate(f):
        x=cx+w*(i/(count-1)-.5)
        contour=math.sin(i/(count-1)*math.pi)**.7
        envelope=.35+.65*abs(math.sin(i*.69+t*8))
        half=h*(.025+strength*.91)*contour*envelope*amount
        colour=rgb(BG,ORANGE,min(1,amount*1.4))
        d.rounded_rectangle((x-1.25,cy-half,x+1.25,cy+half),radius=1.25,fill=colour)


class Film:
    def __init__(self, sound, orientation, url, track_title, artist, scale):
        self.sound=sound
        self.portrait=orientation=="vertical"
        self.master=RESOLUTION[orientation]
        self.width,self.height=[round(v*scale) for v in self.master]
        w,h=self.width,self.height
        self.url=url
        self.track_title=track_title
        self.artist=artist
        # Fine, low-contrast stock texture. A fixed plate keeps type and logo clean.
        rng=np.random.default_rng(769)
        grain=rng.integers(-2,3,(h,w),dtype=np.int16)
        grain[rng.random((h,w))<.54]=0
        self.background=Image.fromarray(np.clip(np.array(BG)+grain[:,:,None],0,255).astype("uint8")).convert("RGBA")
        self.scale=scale

    def frame(self,t):
        w,h=self.width,self.height
        portrait=self.portrait
        canvas=self.background.copy()
        d=ImageDraw.Draw(canvas)
        cuts=self.sound.cuts
        chapter=max(i for i,v in enumerate(cuts[:-1]) if t>=v)
        elapsed=t-cuts[chapter]
        local,signal,kick,phase=self.sound.frame(t)
        cx=w/2
        if chapter==0:
            first_beat=self.sound.beat(1)
            second=self.sound.beat(2)
            feel=self.sound.beat(4)
            mark=self.sound.beat(6)
            if t<first_beat:
                waveform(canvas,cx,h*.5,w*(.43 if portrait else .23),h*.031,signal,remap(t,.02,.26),t)
            elif t<feel:
                size=w*(.177 if portrait else .143)
                x=w*(.085 if portrait else .116)
                y=h*(.338 if portrait else .22)
                kinetic(canvas,"DON’T JUST",t-first_beat,(x,y),size)
                kinetic(canvas,"LISTEN.",t-second,(x,y+size*.75),size,ORANGE,direction=-1)
                waveform(canvas,w*(.27 if portrait else .79),h*(.64 if portrait else .76),w*.23,h*.036,signal,1,t)
            elif t<mark:
                size=w*(.244 if portrait else .238)
                text="FEEL IT."
                x=cx-font(size).getlength(text)/2
                kinetic(canvas,text,t-feel,(x,h*(.42 if portrait else .305)),size,ORANGE,tracking=-size*.017,direction=-1)
            else:
                self.logo(canvas,cx,h*.5,w*(.35 if portrait else .22),t-mark)
            return canvas.convert("RGB")

        device_width=0
        center=(cx,h*.55)
        tilt=0
        notch=0
        work=-1
        on_screen_lyrics=False
        light=1
        if chapter==1:
            intro=remap(elapsed,0,.64)
            push=remap(elapsed,.55,2.82)
            settle=remap(elapsed,3.25,5.3)
            device_width=w*(mix(.63,1.32,push)-.36*settle if portrait else mix(.63,1.16,push)-.24*settle)
            center=(cx,h*(mix(.64,.45,intro)+.085*settle if portrait else mix(.62,.52,intro)+.12*settle))
            tilt=.009*(1-intro)
            on_screen_lyrics=True
            light=remap(elapsed,0,.44)
        elif chapter==2:
            # Settle into a centered product shot and give the light room to move.
            hold=remap(elapsed,0,.68)
            device_width=w*mix(1.04 if portrait else .92,.94 if portrait else .84,hold)
            center=(cx,h*(.505 if portrait else .51))
        elif chapter==3:
            lift=remap(elapsed,0,.96)
            return_wide=remap(elapsed,3.55,4.9)
            device_width=w*mix(.83 if portrait else .73,2.07 if portrait else 1.63,lift)
            device_width=mix(device_width,w*(.96 if portrait else .77),return_wide)
            projected_height=device_width*DEVICE[1]/DEVICE[0]
            notch_center=h*(.36 if portrait else .27)
            focus=notch_center+projected_height*.455
            center=(cx,mix(h*.54,focus,lift*(1-return_wide)))
            tilt=0
            notch=remap(elapsed,self.sound.period,2.5*self.sound.period)*(1-remap(elapsed,6*self.sound.period,7*self.sound.period))
            light=.65
        elif chapter==4:
            edit_span = cuts[5]-cuts[4]
            work = sum(t>=self.sound.nearest_beat(cuts[4]+edit_span*n/3) for n in (1,2))
            zoom=remap(elapsed,0,.75)
            device_width=w*((.85+.16*zoom) if portrait else (.59+.08*zoom))
            center=(cx if portrait else w*.653, h*(.43 if portrait else .5))
            tilt=0
            notch=.91*remap(elapsed,.12,.61)*(1-remap(elapsed,4.11,4.6))
            on_screen_lyrics=True
        else:
            enter=remap(elapsed,0,.58)
            hide=remap(t,28.73,29.24)
            center=(cx if portrait else w*.71,h*(.68 if portrait else .48))
            device_width=w*(.86 if portrait else .51)
            tilt=0
            on_screen_lyrics=True
            light=(1-hide)*enter

        screen = desktop(t, local, signal, notch, work, on_screen_lyrics, light,
                         self.track_title, self.artist, phase, LYRICS, COVER, DURATION)
        if chapter == 3 and elapsed < 3.65:
            # Pointer moves onto the physical cutout and travels off it before collapse.
            pointer = ImageDraw.Draw(screen)
            move = remap(elapsed, .18, .80)
            leave = remap(elapsed, 2.85, 3.65)
            x = SW/2 + 68*(1-move) + 76*leave
            y = 9 + 36*(1-move) + 75*leave
            points = [(0,0),(1,15),(4,10),(9,14),(11,12),(7,8),(12,7)]
            pointer.polygon([device_pixels(x+dx,y+dy) for dx,dy in points],
                            fill=PAPER, outline=(14,12,10), width=DEVICE_SAMPLE)
        device=device_frame(screen,kick*.65+.35)
        if chapter in (1,5):
            alpha=remap(elapsed,0,.28) if chapter==1 else remap(elapsed,0,.4)*(1-remap(t,28.73,29.21))
            device.putalpha(device.getchannel("A").point(lambda x:round(x*alpha)))
        place_device(canvas,device,center,device_width,tilt)

        if chapter==1 and elapsed>3.07:
            self.caption(canvas,[("EVERY BEAT.",PAPER),("EVERY WORD.",ORANGE)],elapsed-3.07,.70 if portrait else .096,.104,.76)
        elif chapter==2:
            if elapsed>2.97:
                self.caption(canvas,[("SOUND.",PAPER),("WITHOUT BOUNDARIES.",ORANGE)],
                             elapsed-2.97,.71 if portrait else .095,.112,.81)
        elif chapter==3 and elapsed>2.35:
            self.caption(canvas,[("RIGHT WHERE",PAPER),("IT BELONGS.",ORANGE)],
                         elapsed-2.35,.70 if portrait else .65,.115 if portrait else .096,.79)
        elif chapter==4:
            story=[("YOUR MUSIC.",PAPER),("YOUR SPACE.",PAPER),("YOUR RULES.",ORANGE)]
            if portrait:
                self.caption(canvas,story,elapsed-.35,.668,.094,.69)
            else:
                title(canvas,story,elapsed-.35,w*.075,h*.345,fit_size(story,w*.239,w*.071),.78)
        if chapter==5:
            self.ending(canvas,t,elapsed,signal)
        return canvas.convert("RGB")

    def caption(self, canvas, lines, elapsed, top, size, width):
        w,h=canvas.size
        if elapsed<-.04:
            return
        x=w*(.085 if self.portrait else .105)
        y=h*top
        size=fit_size(lines,w*width,w*size)
        # Dark mask unifies the last shot with the editorial end of the beat.
        if top>.6:
            d=ImageDraw.Draw(canvas)
            d.rectangle((0,y-h*.017,w,h),fill=BG)
            d.line((x,y-h*.022,x+w*.058,y-h*.022),fill=ORANGE,width=max(1,round(w*.0017)))
        title(canvas,lines,elapsed,x,y,size)

    @staticmethod
    def logo(canvas,x,y,width,time):
        amount=remap(time,.015,.33)
        if amount<=0:
            return
        w=round(width)
        h=round(w*MARK.height/MARK.width)
        logo=MARK.resize((w,h),Image.Resampling.LANCZOS)
        if amount<1:
            # Reveal original pixels with a travelling hard mask. The artwork is unchanged.
            stop=max(1,round(w*amount))
            logo=logo.crop((0,0,stop,h))
        canvas.alpha_composite(logo,(round(x-w/2),round(y-h/2)))

    def ending(self,canvas,t,elapsed,signal):
        w,h=canvas.size
        if t>=self.sound.finale_hit:
            plate=self.background.copy()
            waveform(plate,w/2,h*.5,w*(.48 if self.portrait else .31),h*.034,
                     np.maximum(signal,.16),1-remap(t,self.sound.finale_hit,29.94),t)
            canvas.paste(plate)
            return
        if self.portrait:
            x=w*.13
            title_y=h*.271
            self.logo(canvas,w*.245,h*.186,w*.21,elapsed-.08)
            size=w*.205
        else:
            x=w*.105
            title_y=h*.374
            self.logo(canvas,w*.185,h*.294,w*.16,elapsed-.08)
            size=w*.129
        kinetic(canvas,"PULSE.",elapsed-.29,(x,title_y),size)
        d=ImageDraw.Draw(canvas)
        if elapsed>.66:
            type_size=w*(.038 if self.portrait else .022)
            line_text(d,(x,title_y+size*.91),"FREE FOR macOS.",type_size)
        if elapsed>.93:
            line_text(d,(x,title_y+size*1.19),"AVAILABLE NOW.",w*(.034 if self.portrait else .018),ORANGE)
        if self.url and elapsed>1.1:
            line_text(d,(x,title_y+size*1.45),self.url,w*(.022 if self.portrait else .011),MUTED,True)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--format",choices=RESOLUTION,default="landscape")
    parser.add_argument("--output",type=Path)
    parser.add_argument("--soundtrack",type=Path,default=SOUNDTRACK)
    parser.add_argument("--title",default=SCORE["title"])
    parser.add_argument("--artist",default=SCORE["artist"])
    parser.add_argument("--url",default="")
    parser.add_argument("--cover",type=Path,help="Optional replacement track artwork")
    parser.add_argument("--cue-file",type=Path,help="Optional JSON array of [line, absolute word times]")
    parser.add_argument("--preview",action="store_true",help="Render a contact sheet of the actual frame generator")
    parser.add_argument("--scale",type=float,default=1)
    args=parser.parse_args()
    sound = Sound(args.soundtrack)
    global COVER
    if args.cover:
        COVER = Image.open(args.cover).convert("RGBA")
    if args.cue_file:
        LYRICS[:]=json.loads(args.cue_file.read_text())
    elif not sound.is_original_score:
        LYRICS.clear()
    print(f"Audio {sound.length:.3f}s · detected {sound.detected_bpm:.1f} BPM · grid {60/sound.period:.1f} BPM · cuts {sound.cuts}",flush=True)
    film=Film(sound,args.format,args.url,args.title,args.artist,args.scale)
    output=args.output or HERE/"output"/("pulse-launch-"+args.format+(".jpg" if args.preview else ".mp4"))
    output.parent.mkdir(parents=True,exist_ok=True)
    if args.preview:
        times=[.38,1.76,2.96,3.93,4.72,6.84,9.35,10.65,12.76,14.94,16.84,18.23,21.9,23.06,25.1,27.4,28.53,29.52]
        tile=(220,391) if film.portrait else (384,216)
        columns=6 if film.portrait else 4
        sheet=Image.new("RGB",(columns*tile[0],math.ceil(len(times)/columns)*(tile[1]+22)),BG)
        d=ImageDraw.Draw(sheet)
        for i,t in enumerate(times):
            x=(i%columns)*tile[0]; y=(i//columns)*(tile[1]+22)
            sheet.paste(film.frame(t).resize(tile,Image.Resampling.LANCZOS),(x,y))
            line_text(d,(x+7,y+tile[1]+4),f"{t:05.2f}s",13,MUTED,True)
        sheet.save(output,quality=91)
        return
    with tempfile.TemporaryDirectory(prefix="pulse-film-") as temporary:
        audio=Path(temporary)/"soundtrack.f32"
        sound.write_audio(audio)
        w,h=film.width,film.height
        command=["ffmpeg","-hide_banner","-loglevel","error","-y",
                 "-f","rawvideo","-pix_fmt","rgb24","-s",f"{w}x{h}","-r",str(FPS),"-i","-",
                 "-f","f32le","-ar","48000","-ac","2","-i",str(audio),
                 "-vf",f"scale={film.master[0]}:{film.master[1]}:flags=lanczos,format=yuv420p",
                 "-c:v","libx264","-preset","medium","-crf","12","-threads","5",
                 "-c:a","aac","-b:a","320k","-movflags","+faststart",
                 "-color_primaries","bt709","-color_trc","bt709","-colorspace","bt709",
                 "-t",str(DURATION),str(output)]
        with subprocess.Popen(command,stdin=subprocess.PIPE) as encoder:
            for n in range(FPS*DURATION):
                encoder.stdin.write(film.frame(n/FPS).tobytes())
                if n%300==0:
                    print(f"{args.format} rendered {n/FPS:.0f}s",flush=True)
            encoder.stdin.close()
            if encoder.wait()!=0:
                raise RuntimeError("FFmpeg export failed")
    print(output,flush=True)


if __name__=="__main__":
    main()
