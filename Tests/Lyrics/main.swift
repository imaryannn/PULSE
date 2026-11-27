import Foundation

let sheet = LyricSheet("[offset:+250]\n[00:02.50][01:00.00]नमस्ते\n[0:04.125]ਸਤ ਸ੍ਰੀ ਅਕਾਲ\n[00:06.00]\n[00:08]Hello")
precondition(sheet.line(at:2.24).isEmpty)
precondition(sheet.line(at:2.25) == "नमस्ते")
precondition(sheet.line(at:4) == "ਸਤ ਸ੍ਰੀ ਅਕਾਲ")
precondition(sheet.line(at:6).isEmpty)
precondition(sheet.line(at:61) == "नमस्ते")
precondition(sheet.line(at:8) == "Hello")
precondition(LyricSheet("Untimed words").line(at:12).isEmpty)
print("PASS multilingual LRC, offsets, blank cues, repeated timestamps and backwards seeks")

let enhanced = LyricSheet("[offset:+250]\n[00:02.00]<00:02.15>ਦਿਲ <00:02.90>ਦੀ <00:03.25>ਧੜਕਣ\n[00:04.00]\n[00:05.00]ordinary line")
let words = enhanced.cue(at: 2.5)!.words
precondition(words.map(\.text) == ["ਦਿਲ", "ਦੀ", "ਧੜਕਣ"])
precondition(abs(words[0].startsAt - 1.9) < 0.0001)
precondition(abs(words[1].startsAt - 2.65) < 0.0001)
precondition(words[1].progress(at: 2.6) == 0)
precondition(words[1].progress(at: 2.7) > 0 && words[1].progress(at: 2.7) < 1)
precondition(words[1].progress(at: 3.0) == 1)
precondition(enhanced.cue(at: 4)?.words.isEmpty == true)
let estimated = enhanced.cue(at: 5)!.words
precondition(estimated.count == 2 && estimated[1].startsAt > estimated[0].startsAt)
let repeats = LyricSheet("[00:02][00:42]<00:02.25>Repeat")
precondition(abs(repeats.cue(at: 43)!.words[0].startsAt - 42.25) < 0.0001)
print("PASS enhanced LRC word marks, interpolation, Gurmukhi and repeated word timing")

let preview = LyricSheet("[00:02]ready now\n[00:05]<00:05>wait <00:08.92>here\n[00:09]next line\n[00:11]")
precondition(preview.displayCue(at: 1.75) == nil)
let ready = preview.displayCue(at: 1.90)!
precondition(ready.text == "ready now" && ready.words.allSatisfy { $0.progress(at: 1.90) == 0 })
precondition(preview.displayCue(at: 8.95)?.text == "wait here")
precondition(preview.displayCue(at: 9)?.text == "next line")
precondition(preview.displayCue(at: 10.95)?.text == "next line")
precondition(preview.displayCue(at: 11)?.words.isEmpty == true)
print("PASS dimmed line preview, active-word hold and timed blanks")
