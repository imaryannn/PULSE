#!/usr/bin/env python3
"""Generate the original Pulse Sessions soundtrack, word cues and cover art."""
import argparse
import json
import math
import shutil
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ASSETS = Path(__file__).resolve().parent / "assets"
RATE = 48000
BPM = 112
BEAT = 60 / BPM
LENGTH = 30
TITLE = "Signal After Dark"
ARTIST = "Pulse Sessions"
RNG = np.random.default_rng(607)


def timebase(seconds):
    return np.arange(round(seconds * RATE)) / RATE


def frequency(note):
    return 440 * 2 ** ((note - 69) / 12)


def smooth_edges(t, attack=.006, release=.04):
    return np.minimum(np.minimum(1, t / attack), np.minimum(1, (t[-1] - t) / release))


def bandpass(signal, lo, hi):
    freq = np.fft.rfftfreq(len(signal), 1 / RATE)
    shape = np.clip((freq - lo * .8) / (lo * .2), 0, 1)
    shape *= np.clip((hi * 1.2 - freq) / (hi * .2), 0, 1)
    return np.fft.irfft(np.fft.rfft(signal) * shape, n=len(signal))


def oscillator(t, hz, harmonics, phase=0):
    return sum(level * np.sin(2 * np.pi * hz * i * t + phase)
               for i, level in enumerate(harmonics, start=1))


def kick(accent):
    t = timebase(.42)
    phase = 2 * np.pi * (48 * t + 70 * .018 * (1 - np.exp(-t / .018)))
    body = np.sin(phase) * np.exp(-t / .092)
    click = bandpass(RNG.normal(size=len(t)), 1600, 4300) * np.exp(-t/.009)
    return accent * np.tanh(1.35 * body + .16 * click) * smooth_edges(t, .002, .027)


def snap(accent):
    t = timebase(.20)
    noise = bandpass(RNG.normal(size=len(t)), 850, 13500)
    clap = .76 * np.exp(-t / .037) + .40 * np.exp(-((t-.021)/.007)**2)
    body = np.sin(2 * np.pi * (201*t + .7*(1-np.exp(-t/.014)))) * np.exp(-t/.042)
    return accent * (.57*noise*clap + .24*body) * smooth_edges(t, .003, .02)


def hat(length):
    t = timebase(length)
    noise = bandpass(RNG.normal(size=len(t)), 6500, 18000)
    return noise * np.exp(-t/(length*.26)) * smooth_edges(t, .002, .02)


def bass(note, length):
    t = timebase(length)
    hz = frequency(note)
    wave = oscillator(t, hz, [1,.20,.13,.08,.045,.035])
    buzz = oscillator(t, hz, [0,.17,.23,.13,.085,.05]) * np.exp(-t/.055)
    return np.tanh(wave + buzz) * smooth_edges(t,.009,.065) * np.exp(-t/.48)


def keys(note, length, phase=0):
    t = timebase(length)
    hz = frequency(note)
    wave = np.sin(2*np.pi*hz*t + .75*np.exp(-t/.09)*np.sin(2*np.pi*hz*2*t))
    wave += .28*oscillator(t,hz*1.004,[1,.27,.09],phase)
    wave += .14*oscillator(t,hz*.997,[1,.26],-phase)
    return wave * smooth_edges(t,.009,.085) * np.exp(-t/(length*.29))


def vocal(word, note, duration, workspace, espeak):
    path = workspace / "voice.wav"
    subprocess.run([espeak, "-v", "en-us", "-s", "150", "-p", "35", "-w", str(path), word], check=True)
    with wave.open(str(path), "rb") as stream:
        source_rate = stream.getframerate()
        data = np.frombuffer(stream.readframes(stream.getnframes()), dtype="<i2") / 32768
    active=np.flatnonzero(np.abs(data)>.009)
    if not len(active):
        return np.zeros(round(duration*RATE))
    data=data[max(0,active[0]-7):min(len(data),active[-1]+round(source_rate*.025))]
    t=timebase(duration)
    spoken=np.interp(np.linspace(0,len(data)-1,len(t)), np.arange(len(data)), data)
    spoken=bandpass(spoken, 170, 6500)
    hz=frequency(note)
    mod=t + np.sin(2*np.pi*4.5*t)*.00025
    carrier=oscillator(mod,hz,[1,.67,.34,.26,.21,.16,.13,.12,.09,.08,.07,.06,.06,.05,.04,.03])
    carrier+=.30*oscillator(mod,hz*2.002,[1,.44,.27,.14,.09,.08,.06])
    vocoded=np.zeros(len(t))
    blocks=np.arange(0,len(t),160)
    edges=np.geomspace(200,6700,14)
    for lo,hi in zip(edges,edges[1:]):
        voice=bandpass(spoken,lo,hi)
        rms=np.array([np.sqrt(np.mean(voice[start:start+160]**2)) for start in blocks])
        weight=np.interp(np.arange(len(t)),blocks,rms)
        vocoded+=bandpass(carrier,lo,hi)*weight*6
    level = max(.025,np.sqrt(np.mean(spoken**2)))
    voice = (0.89*spoken + .48*vocoded) * min(2.5,.15/level)
    return np.tanh(voice*2.1)*smooth_edges(t,.006,.035)


def create_score(beats_only=False):
    espeak=shutil.which("espeak-ng")
    if not beats_only and not espeak:
        raise SystemExit("Install eSpeak NG to regenerate the original vocal synthesis.")
    song=np.zeros((int(LENGTH*RATE),2))
    voices=np.zeros_like(song)
    vocal_space=np.zeros(len(song))
    def place(sample, beat, level=1, pan=0, vocal_take=False):
        start=round(beat*BEAT*RATE)
        end=min(len(song),start+len(sample))
        if end<=start:
            return
        stereo=np.sqrt([.5-pan*.5,.5+pan*.5])
        bus=voices if vocal_take else song
        bus[start:end]+=level*sample[:end-start,None]*stereo
        if vocal_take and level>.3:
            window=timebase((end-start)/RATE)
            vocal_space[start:end]=np.maximum(vocal_space[start:end],smooth_edges(window,.045,.060))

    chords=[
        [45,57,60,64,67], [41,53,57,60,64], [48,55,60,64,67], [43,55,59,62,65],
        [45,57,60,64,69], [41,53,57,60,65], [48,55,60,64,71], [43,55,59,62,67],
        [45,57,60,64,72], [48,55,60,64,67], [41,53,57,60,69], [43,55,59,62,67],
        [41,53,57,60,64], [45,57,60,64,69],
    ]
    syncopation=[
        [(0,0),(1.5,12),(2.75,7)], [(0,0),(.75,0),(1.75,12),(3,7)],
        [(0,0),(.75,12),(1.5,7),(2,0),(3.25,10)], [(0,0),(1,12),(2.25,7),(3.5,12)],
    ]
    for bar,chord in enumerate(chords):
        start=bar*4
        opening=bar<2
        breakdown=bar==8
        ending=bar==13
        hits=([0,1,2,3] if not opening else [0,2,3.5]) if not breakdown else [0,2.5]
        if ending:
            hits=[0,1,2]
        for i,b in enumerate(hits):
            place(kick(1.0),start+b,.48 if i==0 else .38)
        for b in ([1,3] if not opening else [3]):
            if not (ending and b>2):
                place(snap(1),start+b,.24, (.08 if bar%2 else -.08))
        for i in range(8 if not ending else 5):
            if (opening and i%2==0) or (breakdown and i in [1,3,5]):
                continue
            length=.105 if i%4==2 else .054
            place(hat(length),start+i*.5+(i%2)*.035,.08 if i%2 else .04,(-.47 if i%2 else .38))
        if bar in (1,4,7,11,12):
            for i,b in enumerate([3,3.25,3.5,3.75]):
                place(snap(.4+i*.19),start+b,.07+i*.019,(-1)**i*.3)
        if beats_only:
            if bar in (2, 6, 9, 12):
                place(kick(.62), start+2.75, .24)
            if bar in (4, 7, 10, 11, 12):
                place(hat(.15), start+3.52, .15, .34)
            continue
        pattern=syncopation[(bar+bar//4)%len(syncopation)]
        for i,(b,n) in enumerate(pattern):
            if ending and b>2:
                continue
            next_beat=pattern[i+1][0] if i+1<len(pattern) else 4
            place(bass(chord[0]-12+n,min(.73,(next_beat-b)*BEAT*.93)),start+b+.035,.37 if not breakdown else .21)
        accents = ([.5,2.5,3.5] if opening else [.5,1.75,2.5,3.5]) if not ending else [.5,1,2]
        for stab in accents:
            for i,note in enumerate(chord[1:]):
                place(keys(note,.45 if stab!=2 else .95,i*.45),start+stab+i*.008,
                      .055 if not opening else .043,(i-1.5)*.30)
        if bar in (3,6,7,10,11,12):
            for i,note in enumerate((chord[-1]+12, chord[-2]+12,chord[-1]+7)):
                at=start+2.5+i*.42
                place(keys(note,.54,i),at,.066,(-1)**i*.42)
                place(keys(note,.39,i),at+.5,.018,(-1)**(i+1)*.68)

    # A resolved chord and drum downbeat. Everything rings out naturally inside the 30s master.
    place(kick(1),54,.50)
    if beats_only:
        place(snap(.95), 54, .24)
        place(hat(.62), 54, .15, .32)
    else:
        for i,note in enumerate([33,45,57,60,64,69]):
            place(keys(note,1.04,i),54,.10 if i==0 else .079,(i-2.5)*.25)

    lines=[
        ("Feel the room light up",[8.25,8.85,9.40,10.03,10.64],[64,64,67,69,67]),
        ("Let the rhythm take hold",[12.0,12.54,13.0,13.73,14.39],[64,64,69,71,67]),
        ("Send a signal through the dark",[16.15,16.71,17.08,17.86,18.48,18.93],[67,67,69,67,64,64]),
        ("Leave the city far below",[39.9,40.57,41.0,41.63,42.30],[67,67,69,71,69]),
        ("Catch the colour as it moves",[43.95,44.52,44.95,45.63,46.04,46.72],[64,64,67,69,69,67]),
        ("Keep that feeling in the room",[48.1,48.65,49.16,49.94,50.4,50.85],[67,67,69,67,64,69]),
        ("Glow",[53.0],[69])
    ]
    if not beats_only:
        with tempfile.TemporaryDirectory(prefix="pulse-voice-") as folder:
            for phrase,marks,notes in lines:
                for i,(word,beat,note) in enumerate(zip(phrase.split(),marks,notes)):
                    room=(marks[i+1]-beat)*BEAT if i+1<len(marks) else (.49 if phrase!="Glow" else .70)
                    take=vocal(word,note,max(.13,room-.018),Path(folder),espeak)
                    place(take,beat,.69,vocal_take=True)
                    place(take,beat+.33,.049,-.56,vocal_take=True)
                    place(take,beat+.52,.027,.62,vocal_take=True)
    song=np.tanh(song*1.56) if beats_only else np.tanh((song*(1-.25*vocal_space[:,None])+voices)*1.19)
    song*=min(1,.91/np.max(np.abs(song)))
    song[-2880:]*=np.linspace(1,0,2880)[:,None]
    name = "signal-after-dark-beats" if beats_only else "signal-after-dark"
    with wave.open(str(ASSETS/f"{name}.wav"),"wb") as file:
        file.setparams((2,2,RATE,0,"NONE",""))
        file.writeframes((song*32767).astype("<i2").tobytes())
    timing={
        "title":TITLE + " (Beat Edit)" if beats_only else TITLE,"artist":ARTIST,"bpm":BPM,"duration":LENGTH,
        "finale_offset":54*BEAT,
        "cues":[[words,[round((round(t*4)/4 if beats_only else t)*BEAT,5)
                        for t in marks]] for words,marks,_ in lines],
    }
    (ASSETS/f"{name}.json").write_text(json.dumps(timing,indent=2)+"\n")


def create_cover():
    size = 560
    image = Image.new("RGB", (size, size), (23, 19, 17))
    draw = ImageDraw.Draw(image)
    for x in range(18,size,23):
        draw.line((x,16,x,size-17),fill="#302622")
    for y in range(18,size,23):
        draw.line((16,y,size-17,y),fill="#302622")
    for i in range(14):
        start=16+i*13
        draw.arc((118-i*4,88-i*4,472+i*4,442+i*4),205+i*2,350,fill=(255,86+i*5,40+i*6),width=2)
        draw.line((24,start,42+i*2,start),fill="#924129",width=2)
    face=ASSETS/"BarlowCondensed-ExtraBold.ttf"
    draw.text((29,359),"SIGNAL",font=ImageFont.truetype(face,76),fill="#f5ede4")
    draw.text((31,427),"AFTER DARK",font=ImageFont.truetype(face,70),fill="#ff5c28")
    image.save(ASSETS/"signal-after-dark.png",optimize=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--beats-only", action="store_true")
    create_score(beats_only=parser.parse_args().beats_only)
    create_cover()
