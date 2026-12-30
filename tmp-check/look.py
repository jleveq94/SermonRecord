# Opens a disk image and says how much of its window has the cream background, over time.
import subprocess, sys, time
from collections import Counter
from PIL import Image
name, path, volume = sys.argv[1:4]
run = lambda *a: subprocess.run(a, capture_output=True, text=True)
r = run('hdiutil', 'attach', '-quiet', path); 
run('open', f'/Volumes/{volume}')
start = time.time(); out = []
def look():
    shot = f'shots/{name}-{int(time.time()-start)}.png'
    run('screencapture', '-x', shot)
    im = Image.open(shot).convert('RGB'); s = im.width / 1024
    area = im.crop((int(215*s), int(130*s), int(820*s), int(600*s))).resize((151, 117), 0)
    c = Counter(area.getdata()).most_common(1)[0]
    return f'{int(time.time()-start)}s {c[0]} {c[1]*100//(151*117)}%'
for wait in (3, 7, 15): time.sleep(wait); out.append(look())
run('osascript', '-e', 'tell application "Finder" to close every window')
time.sleep(2); run('open', f'/Volumes/{volume}'); time.sleep(5); out.append('reopened ' + look())
r2 = run('osascript', '-e', f'tell application "Finder" to get background picture of icon view options of container window of disk "{volume}"')
run('osascript', '-e', 'tell application "Finder" to close every window')
run('hdiutil', 'detach', '-quiet', '-force', f'/Volumes/{volume}')
print(f'::notice::{name}: ' + ' | '.join(out) + f' | finder: {(r2.stdout + r2.stderr).strip()[:150]}', flush=True)
