"""Encode only bounded, rendered JPEG pixels. Never forward source metadata."""
import base64
from io import BytesIO
from PIL import Image


def preview_uri(data, limit):
    if len(data) > 4 * 1024 * 1024:
        raise ValueError('Oversized preview')
    with Image.open(BytesIO(data), formats=['JPEG']) as source:
        if max(source.size) > limit:
            raise ValueError('Oversized preview')
        image = source.convert('RGB')
        image.info.clear()
        out = BytesIO()
        image.save(out, 'JPEG', quality=90)
    return 'data:image/jpeg;base64,' + base64.b64encode(out.getvalue()).decode('ascii')
