"""Local, in-memory rendering of Discord attachments from monitor readings."""
from io import BytesIO

from PIL import Image, ImageDraw, ImageFont

BACKGROUND = "#101824"
SURFACE = "#1e2b3c"
INK = "#f2f5fa"
MUTED = "#c0cada"
ORANGE = "#ffb454"


def number(value):
    return f"{value:.1f}".rstrip("0").rstrip(".").replace(".", ",")


def label(draw, position, text, size, color=INK):
    draw.text(position, text, font=ImageFont.load_default(size=size), fill=color)


def png(image):
    output = BytesIO()
    image.save(output, format="PNG")
    return output.getvalue()


def chart(metrics):
    image = Image.new("RGB", (720, 302), BACKGROUND)
    draw = ImageDraw.Draw(image)
    for index, (key, title, unit, color) in enumerate((
        ("cpu", "Procesador", "%", "#81adff"), ("ram", "Memoria", "%", "#c2a4ff"),
        ("temp", "Temperatura", "°C", ORANGE), ("disk", "Disco", "%", "#68dcaf"),
    )):
        x = 12 + (index % 2) * 354
        y = 12 + (index // 2) * 145
        draw.rounded_rectangle((x, y, x + 341, y + 132), radius=14, fill=SURFACE)
        label(draw, (x + 18, y + 11), title, 23, MUTED)
        value = metrics.get(key)
        if value is None:
            label(draw, (x + 18, y + 54), "Sin lectura", 32)
            continue
        label(draw, (x + 18, y + 39), f"{number(value)} {unit}", 49, color)
        if unit == "%":
            draw.line((x + 18, y + 111, x + 322, y + 111), fill="#425168", width=7)
            if value > 0:
                draw.line((x + 18, y + 111, x + 18 + 304 * min(value, 100) / 100, y + 111), fill=color, width=7)
    return png(image)


def thermal_chart(samples, warn, shutdown):
    image = Image.new("RGB", (720, 264), BACKGROUND)
    draw = ImageDraw.Draw(image)
    readings = [v for _, v in samples if v is not None]
    low = min(readings + [warn]) - 3
    high = max(readings + [shutdown]) + 3
    def y(value):
        return 214 - (value - low) * 170 / (high - low)
    label(draw, (18, 6), "Temperatura máxima del equipo", 24)
    for value, title, color in [(warn, "Aviso", ORANGE), (shutdown, "Apagado", "#ff9097")]:
        level = y(value)
        for x in range(18, 482, 16):
            draw.line((x, level, x + 8, level), fill=color, width=2)
    label(draw, (495, 75), f"Aviso  {number(warn)} °C", 22, ORANGE)
    label(draw, (495, 120), f"Apagado  {number(shutdown)} °C", 21, "#ff9097")
    start, end = samples[0][0], samples[-1][0]
    previous = None
    for timestamp, value in samples:
        if value is None:
            previous = None
            continue
        x = 478 if end == start else 18 + 460 * (timestamp-start)/(end-start)
        point = (x, y(value))
        if previous:
            draw.line((previous, point), fill=ORANGE, width=4)
        draw.ellipse((x-3, point[1]-3, x+3, point[1]+3), fill=ORANGE)
        previous = point
    label(draw, (18, 225), f"Hace {round(end-start)} s" if end > start else "Primera lectura", 20, MUTED)
    label(draw, (421, 225), "Ahora", 20, MUTED)
    return png(image)
