"""Read-only Android monitor. Set LAB_ANDROID_LINK to one paired bridge ID
and LAB_ANDROID_SERIALS to comma-separated approved ADB serials on the PC.
Only grant access to dedicated test phones. Requires Pillow. Frames are masked before transfer.
"""
import io, base64, os, re, subprocess, time, uuid

sessions = {}

def adb(*args):
    return subprocess.check_output(["adb", *args], timeout=8,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))

MASK_PROTOCOL = "rows16-ocr-v1"

def detect_text(data, width, height):
    # Process the actual captured pixels locally. Never log or persist OCR output.
    result = subprocess.run(["tesseract", "stdin", "stdout", "--psm", "11", "tsv"],
                            input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            timeout=8, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    if result.returncode or len(result.stdout) > 4_000_000:
        raise ValueError()
    lines = result.stdout.decode("utf-8").splitlines()
    if not lines or lines[0].split("\t") != "level page_num block_num par_num line_num word_num left top width height conf text".split():
        raise ValueError()
    boxes = []
    page = False
    for line in lines[1:]:
        cells = line.split("\t", 11)
        if len(cells) != 12 or cells[1] != "1":
            raise ValueError()
        level = int(cells[0])
        x, y, w, h = map(int, cells[6:10])
        if level not in range(1, 6) or min(x, y) < 0 or min(w, h) <= 0 or x+w > width or y+h > height:
            raise ValueError()
        if level == 1:
            if page or (x,y,w,h) != (0,0,width,height):
                raise ValueError()
            page = True
        elif not page:
            raise ValueError()
        if level == 5:
            if not cells[11].strip() or not 0 <= float(cells[10]) <= 100:
                raise ValueError()
            # Cover the full horizontal band including adjacent characters and gaps.
            margin = max(2, h // 2)
            boxes.append((0, max(0,y-margin), width, min(height,y+h+margin)))
    if not boxes:
        raise ValueError()
    return boxes

def protected_frame(data, mask):
    from PIL import Image
    if not isinstance(mask,str) or not re.fullmatch(r"[01]{16}",mask) or "1" not in mask:
        raise ValueError()
    with Image.open(io.BytesIO(data),formats=["PNG"]) as source:
        w,h=source.size
        if w*h>16000000 or h<16: raise ValueError()
        if getattr(source, "n_frames", 1) != 1:
            raise ValueError()
        frame=source.convert("RGB")
        frame.info.clear()
        pixels = io.BytesIO()
        frame.save(pixels, format="PNG")
        for box in detect_text(pixels.getvalue(), w, h):
            frame.paste((0,0,0), box)
        for i,bit in enumerate(mask):
            if bit=="1": frame.paste((0,0,0),(0,h*i//16,w,(h*(i+1)+15)//16))
        buf=io.BytesIO()
        frame.save(buf,format="PNG")
        if buf.tell()>8500000: raise ValueError()
        return buf.getvalue()

def monitor(link, request):
    key = link["id"]
    if not key or key != os.getenv("LAB_ANDROID_LINK"):
        return {"error": "PC’en skal tillade denne parring i LAB_ANDROID_LINK."}
    action = request["action"]
    allowed = os.getenv("LAB_ANDROID_SERIALS", "").split(",")
    devices = [parts[0] for line in adb("devices").decode().splitlines()
               if len(parts := line.split()) == 2 and parts[1] == "device"
               and parts[0] in allowed and re.fullmatch(r"[a-zA-Z0-9._-]{1,80}", parts[0])]
    if action == "phones":
        return {"phones": devices}
    if action == "phoneStart":
        serial = request["serial"]
        if serial not in devices:
            raise ValueError()
        token = uuid.uuid4().hex
        sessions[key] = (serial, token, time.monotonic())
        return {"session": token, "maskProtocol":MASK_PROTOCOL}
    serial, token, last = sessions[key]
    if request["session"] != token or serial not in devices or time.monotonic()-last > 30:
        raise ValueError()
    del sessions[key]
    if action != "phoneFrame":
        raise ValueError()
    data = adb("-s", serial, "exec-out", "screencap", "-p")
    if len(data) > 8_500_000 or not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError()
    data = protected_frame(data, request.get("mask"))
    sessions[key] = (serial, token, time.monotonic())
    return {"session": token, "maskProtocol":MASK_PROTOCOL, "image": base64.b64encode(data).decode()}
