# Renders the weather scene textures (wx-* images). Needs numpy, scipy and Pillow.
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
rng = np.random.default_rng(7)
OUT='tex/'  # then copy into TheFuture/Assets.xcassets/wx-*.imageset

def fbm(h, w, beta=2.0, seed=0):
    """Periodic fractal noise via FFT, normalized 0..1."""
    r = np.random.default_rng(seed)
    noise = r.standard_normal((h, w))
    fy = np.fft.fftfreq(h)[:, None]; fx = np.fft.fftfreq(w)[None, :]
    f = np.sqrt(fx**2 + fy**2); f[0,0] = 1
    spec = np.fft.fft2(noise) / f**(beta/2)
    spec[0,0] = 0
    n = np.real(np.fft.ifft2(spec))
    n = (n - n.min()) / (n.max() - n.min())
    return n

def save_rgba(lum, alpha, name):
    lum = np.clip(lum, 0, 1); alpha = np.clip(alpha, 0, 1)
    rgb = (np.stack([lum]*3, -1) * 255).astype(np.uint8)
    a = (alpha * 255).astype(np.uint8)
    Image.fromarray(np.dstack([rgb, a]), 'RGBA').save(OUT + name)

def smooth(x): x = np.clip(x, 0, 1); return x*x*(3-2*x)

# --- cumulus sprites, painted puff by puff: each billow lit from above, back to front
def cumulus(seed, W=480, H=190):
    r = np.random.default_rng(seed)
    y, x = np.mgrid[0:H, 0:W].astype(float)
    lum = np.zeros((H, W)); alpha = np.zeros((H, W))
    base = H * 0.82
    puffs = []
    for i in range(40):
        u = r.random()
        hump = np.sin(np.pi * u) ** 0.7
        rad = H * (0.09 + 0.11 * r.random()) * (0.55 + 0.6 * hump)
        cx = W * (0.1 + 0.8 * u)
        cy = base - rad * 0.55 - H * 0.45 * hump * r.random() ** 0.7
        puffs.append((cy, cx, rad))
    puffs.sort()  # higher puffs first, so lower (nearer) ones overlap them
    n = fbm(H, W, 2.6, seed + 100)
    for cy, cx, rad in puffs:
        d = np.sqrt(((x - cx) / 1.08) ** 2 + (y - cy) ** 2) / rad
        a = smooth((1.0 - d) * 2.0 + (n - 0.5) * 1.4)
        # lit from above and a little left: bright crown, soft gray belly
        ny = (y - cy) / rad; nx = (x - cx) / rad
        light = 0.80 - 0.30 * ny - 0.08 * nx
        light += 0.12 * smooth((d - 0.75) * 4) * (ny < 0)  # bright rim on top
        light = np.clip(light, 0.45, 1.0)
        lum = lum * (1 - a) + light * a
        alpha = alpha + a * (1 - alpha)
    # flat, darker base
    lum = np.where(alpha > 1e-4, lum / np.maximum(alpha, 1e-4), 1.0)
    cut = smooth((base + 3 - y) / 8)
    alpha *= cut
    lum *= 1 - 0.18 * smooth((y - (base - H * 0.15)) / (H * 0.15))
    fine = fbm(H, W, 1.8, seed + 500)
    alpha = np.clip(alpha * (0.85 + 0.3 * fine), 0, 1)
    wl = gaussian_filter(lum * alpha, 1.5); wa = gaussian_filter(alpha, 1.5)
    lum = np.where(wa > 1e-3, wl / np.maximum(wa, 1e-3), 1.0)
    alpha = gaussian_filter(alpha, 0.8)
    with np.errstate(invalid='ignore'):
        pass
    return lum, alpha

for k in range(3):
    s, a = cumulus(k + 1)
    save_rgba(s, a, f'cloud{k+1}.png')

# --- overcast band, horizontally tileable, dense at top, soft billows toward bottom
W, H = 1200, 150
n = fbm(H, W, 3.0, 50)
n2 = fbm(H, W, 2.4, 51)
y = np.mgrid[0:H, 0:W][0].astype(float) / H
dens = (0.6 * n + 0.4 * n2) * 1.5 - 0.2 - y * 1.0
dens = gaussian_filter(dens, (1.2, 1.8), mode='wrap')
alpha = smooth(dens * 2.0) * smooth((1 - y) * 3)
above = np.cumsum(np.clip(dens, 0, None), axis=0) / H
shade = 1.0 - 0.9 * gaussian_filter(above, 3, mode='wrap') - 0.1 * (n2 - 0.5)
save_rgba(0.5 + 0.5 * np.clip(shade, 0, 1), alpha, 'overcast.png')

# --- fog band, long soft wisps, tileable
W, H = 1200, 120
n = fbm(H, W, 3.2, 60)
n = gaussian_filter(n, (2, 10), mode='wrap')
n = (n - n.min()) / (n.max() - n.min())
y = np.mgrid[0:H, 0:W][0].astype(float) / H
envelope = np.sin(np.pi * y) ** 1.5
alpha = smooth((n - 0.25) * 1.8) * envelope
save_rgba(np.ones_like(alpha), alpha * 0.9, 'fog.png')

# --- raindrop streak: an even hairline with a fading tail and a brighter head
W, H = 7, 120
y, x = np.mgrid[0:H, 0:W].astype(float)
t = y / (H - 1)
core = np.exp(-((x - (W - 1) / 2) ** 2) / (2 * 0.85 ** 2))
alpha = core * (0.15 + 0.85 * t ** 1.6) * smooth((1 - t) * 30) * smooth(t * 8)
save_rgba(np.ones_like(alpha), alpha, 'raindrop.png')

# --- snowflake: soft bokeh disc with a brighter core
S = 64
y, x = np.mgrid[0:S, 0:S].astype(float)
d = np.sqrt((x - S / 2 + 0.5) ** 2 + (y - S / 2 + 0.5) ** 2) / (S / 2)
alpha = 0.55 * smooth((1 - d) * 2.2) + 0.45 * np.exp(-(d / 0.28) ** 2)
save_rgba(np.ones_like(alpha), alpha, 'snowflake.png')

# --- sun rays: fan from the top center, soft and uneven, fading with distance
W, H = 600, 420
y, x = np.mgrid[0:H, 0:W].astype(float)
ox, oy = W / 2, -40
ang = np.arctan2(x - ox, y - oy)  # 0 = straight down
dist = np.sqrt((x - ox) ** 2 + (y - oy) ** 2)
rays = np.zeros_like(ang)
r = np.random.default_rng(9)
for i in range(26):
    a0 = r.uniform(-0.9, 0.9); wdt = r.uniform(0.015, 0.09); st = r.uniform(0.2, 1)
    rays += st * np.exp(-((ang - a0) / wdt) ** 2)
rays = np.clip(rays, 0, 1.2)
fall = np.exp(-dist / (H * 0.5)) * smooth((dist - 30) / 80) * smooth((H - y) / (H * 0.35))
alpha = gaussian_filter(rays * fall, 4)
alpha /= alpha.max()
save_rgba(np.ones_like(alpha), alpha, 'sunrays.png')
print('done')
