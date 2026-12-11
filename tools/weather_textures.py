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

# --- soft cloud sprites: a smooth density field eroded by noise, not distinct puffs
def cumulus(seed, W=480, H=190):
    r = np.random.default_rng(seed)
    y, x = np.mgrid[0:H, 0:W].astype(float)
    dens = np.zeros((H, W))
    base = H * 0.78
    for i in range(7):
        u = 0.25 + 0.5 * r.random()
        hump = np.sin(np.pi * u) ** 0.8
        rx = W * (0.08 + 0.08 * r.random())
        ry = H * (0.14 + 0.14 * r.random()) * (0.6 + 0.5 * hump)
        cx = W * u
        cy = base - ry * (0.8 + 0.6 * r.random())
        dens += np.exp(-(((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2))
    big = fbm(H, W, 3.2, seed + 100)
    mid = fbm(H, W, 2.4, seed + 200)
    fine = fbm(H, W, 1.9, seed + 300)
    dens = dens * (0.15 + 1.7 * big ** 1.3) + 0.5 * (mid - 0.5) + 0.2 * (fine - 0.5)
    dens *= smooth((base + 10 - y) / 22)  # soft, flattish base
    dens = gaussian_filter(dens, 1.0)
    alpha = smooth((dens - 0.22) * 1.3) * 0.95
    edge = np.clip(1 - np.abs(x - W / 2) / (W / 2), 0, 1)
    alpha *= smooth(edge * 6)
    # gentle shading: brighter on top, slightly gray underneath
    above = gaussian_filter(np.cumsum(np.clip(dens, 0, None), axis=0) / H, 6)
    lum = 1.0 - 0.32 * above / max(above.max(), 1e-6) + 0.10 * (fine - 0.5)
    return np.clip(lum, 0, 1), alpha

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
