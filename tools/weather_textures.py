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

# --- cloud sprites, several kinds so a sky isn't uniform
def painted(seed, W, H, n_puffs, rad_range, erosion, blur, flat=0.8):
    """Puffs painted back to front, each lit from above; edges eroded by noise."""
    r = np.random.default_rng(seed)
    y, x = np.mgrid[0:H, 0:W].astype(float)
    C = np.zeros((H, W)); A = np.zeros((H, W))
    base = H * flat
    n = fbm(H, W, 2.6, seed + 100)
    puffs = []
    for i in range(n_puffs):
        u = 0.2 + 0.6 * r.random()
        hump = np.sin(np.pi * (u - 0.2) / 0.6) ** 0.9
        rad = H * (rad_range[0] + (rad_range[1] - rad_range[0]) * r.random()) * (0.5 + 0.6 * hump)
        cy = base - rad * 0.5 - H * 0.35 * hump * r.random() ** 0.8
        puffs.append((cy, W * u, rad))
    puffs.sort()
    for cy, cx, rad in puffs:
        d = np.sqrt(((x - cx) / 1.25) ** 2 + (y - cy) ** 2) / rad
        a = smooth((1.0 - d) * 3.2 + (n - 0.5) * erosion)
        light = np.clip(0.95 - 0.28 * (y - cy) / rad, 0.6, 1.0)
        C = C * (1 - a) + light * a
        A = A + a * (1 - A)
    lum = np.where(A > 1e-4, C / np.maximum(A, 1e-4), 1.0)
    A *= smooth((base + 6 - y) / 14)
    fine = fbm(H, W, 2.0, seed + 500)
    A = np.clip(A * (0.8 + 0.4 * fine), 0, 1)
    wl = gaussian_filter(lum * A, blur); wa = gaussian_filter(A, blur)
    lum = np.where(wa > 1e-3, wl / np.maximum(wa, 1e-3), 1.0)
    A = gaussian_filter(A, blur * 0.6)
    lum = lum - 0.12 * smooth((y - base * 0.7) / (base * 0.3))  # grayer base
    return np.clip(lum, 0, 1), A

def stratus(seed, W, H):
    """A thin, patchy layer: wide, broken up, soft."""
    y, x = np.mgrid[0:H, 0:W].astype(float)
    n = fbm(H, W, 2.8, seed); m = fbm(H, W, 2.0, seed + 1)
    env = np.exp(-((y / H - 0.5) / 0.24) ** 2) * smooth((1 - np.abs(x / W - 0.5) * 2) * 1.6)
    A = smooth((n * 0.9 + m * 0.5 - 0.78) * 3.5) * env
    A = gaussian_filter(A, 1.1)
    lum = 0.95 - 0.2 * (y / H) + 0.08 * (m - 0.5)
    return np.clip(lum, 0, 1), A

def cirrus(seed, W, H):
    """Long wisps, stretched sideways."""
    n = fbm(H, W // 6, 2.4, seed)
    n = np.array(Image.fromarray((n * 255).astype(np.uint8)).resize((W, H), Image.BICUBIC)) / 255.0
    y, x = np.mgrid[0:H, 0:W].astype(float)
    shear = np.roll(n, 0)
    env = np.exp(-((y / H - 0.5) / 0.25) ** 2) * smooth((1 - np.abs(x / W - 0.5) * 2) * 2.5)
    A = smooth((shear - 0.5) * 3.5) * env * 0.8
    A = gaussian_filter(A, (1, 4))
    return np.ones_like(A), A

sprites = [
    painted(1, 480, 190, 16, (0.16, 0.26), 1.4, 1.0),
    painted(2, 480, 190, 14, (0.18, 0.30), 1.5, 1.1),
    painted(3, 360, 150, 9, (0.18, 0.30), 1.6, 1.0),
    stratus(4, 600, 120),
    cirrus(5, 600, 110),
    painted(6, 240, 110, 6, (0.22, 0.34), 1.6, 0.9),
]
for k, (l, a) in enumerate(sprites):
    save_rgba(l, a, f'cloud{k+1}.png')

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

# --- sun rays: broad soft shafts, as through gaps in cloud
W, H = 600, 420
y, x = np.mgrid[0:H, 0:W].astype(float)
ox, oy = W / 2, -40
ang = np.arctan2(x - ox, y - oy)
dist = np.sqrt((x - ox) ** 2 + (y - oy) ** 2)
rays = np.zeros_like(ang)
r = np.random.default_rng(9)
for i in range(9):
    a0 = r.uniform(-0.8, 0.8); wdt = r.uniform(0.06, 0.14); st = r.uniform(0.4, 1)
    rays += st * np.exp(-((ang - a0) / wdt) ** 2)
rays = np.clip(rays, 0, 1.2)
fall = np.exp(-dist / (H * 0.5)) * smooth((dist - 30) / 80) * smooth((H - y) / (H * 0.35))
alpha = gaussian_filter(rays * fall, 10)
alpha /= alpha.max()
save_rgba(np.ones_like(alpha), alpha, 'sunrays.png')
print('done')
