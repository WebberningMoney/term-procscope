"""make_icon.py — 產生 App 圖示的原始圖片（assets/AppIcon.iconset/*.png）。

白話說明：圖示是深色背景上的終端機提示符號「>_」，右上角一顆綠色小燈，代表「有人在看著終端機裡跑的東西」。
會存成 macOS 需要的各種尺寸，編譯時 scripts/build.sh 會用 iconutil 把它們組成 .icns。

重要（macOS 26 以後）：圖示的外框一定要「乖乖待在 Apple 規定的圓角方形（squircle）裡面」。
只要有任何像素超出去（例如陰影），macOS 就會把整個圖示縮小、放進一個灰色的框裡（俗稱 squircle jail）。
所以這裡：
  - 不畫陰影；
  - 外框用「超橢圓」（superellipse，指數 5）畫，形狀接近 Apple 的連續圓角；
  - 比 Apple 的標準範圍（1024 畫布中央 824×824）每邊再往內縮 5 像素，確保不會超出；
  - 圓角方形內完全不透明：所有東西（包含綠燈的光暈）都先疊在不透明的背景上，最後才用遮罩裁成圓角方形。

用法（開發用，需要 Python 和 Pillow）：
  python3 scripts/docs/make_icon.py assets/AppIcon.iconset
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
TOP, BOTTOM = (30, 32, 40), (12, 14, 20)      # 深灰黑漸層
GREEN = (52, 199, 89)


def squircle_mask(supersample=4):
    """超橢圓遮罩：|x/a|^5 + |y/a|^5 <= 1，a＝412−5（每邊內縮 5 像素）。先放大 4 倍畫再縮小，邊緣才平滑。"""
    big = S * supersample
    a = (412 - 5) * supersample
    c = big / 2
    n = 5.0
    mask = Image.new("L", (big, big), 0)
    px = mask.load()
    for yy in range(big):
        dy = abs((yy + 0.5 - c) / a)
        if dy > 1:
            continue
        dx = (1 - dy ** n) ** (1 / n)
        x0 = int(c - dx * a)
        x1 = int(c + dx * a)
        for xx in range(max(x0, 0), min(x1, big)):
            px[xx, yy] = 255
    return mask.resize((S, S), Image.LANCZOS)


def vertical_gradient(top, bottom):
    g = Image.new("RGBA", (S, S))
    d = ImageDraw.Draw(g)
    for y in range(S):
        t = min(max((y - 100) / 824, 0), 1)
        d.line([(0, y), (S, y)], fill=tuple(int(top[i] * (1 - t) + bottom[i] * t) for i in range(3)) + (255,))
    return g


def glow(box, radius, color, strength):
    """柔和的光暈：先畫一個實心圓，再模糊。"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(box, fill=color + (255,))
    layer = layer.filter(ImageFilter.GaussianBlur(radius))
    layer.putalpha(layer.getchannel("A").point(lambda v: min(255, int(v * strength))))
    return layer


def make():
    bg = vertical_gradient(TOP, BOTTOM)
    # 右上角綠燈的光暈（疊在不透明的背景上，所以不會產生半透明的洞）
    bg.alpha_composite(glow([700, 250, 800, 350], 24, GREEN, 0.9))
    d = ImageDraw.Draw(bg)
    # 提示符號 >
    d.line([(250, 360), (440, 512), (250, 664)], fill=(255, 255, 255, 255), width=78, joint="curve")
    for (x, y) in [(250, 360), (440, 512), (250, 664)]:
        d.ellipse([x - 39, y - 39, x + 39, y + 39], fill=(255, 255, 255, 255))
    # 底線 _（綠色）
    d.rounded_rectangle([500, 650, 780, 718], radius=34, fill=GREEN + (255,))
    # 綠色小燈
    d.ellipse([712, 262, 788, 338], fill=GREEN + (255,))
    # 半透明的外圈要畫在獨立的一層再「疊」上去：直接用半透明顏色畫，會把背景的透明度一起改掉，圖示就有半透明的洞
    ring = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(ring).ellipse([694, 244, 806, 356], outline=GREEN + (130,), width=8)
    bg.alpha_composite(ring)

    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    img.paste(bg, (0, 0), squircle_mask())
    return img


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "assets/AppIcon.iconset"
    os.makedirs(out, exist_ok=True)
    icon = make()
    for base in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(os.path.join(out, name))
    print("已產生", out)
