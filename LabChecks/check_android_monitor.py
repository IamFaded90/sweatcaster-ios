"""Offline protocol tests with mocked ADB, no physical device required."""
import os, sys
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "LabBridge"))
import android_monitor as android

link = {"id":"paired"}
def invoke(action, **fields):
    return android.monitor(link, dict(action=action, **fields))

def reject(**fields):
    try:
        invoke(**fields)
    except (ValueError, KeyError):
        return
    raise AssertionError("Unexpected access")

with patch.dict(os.environ, LAB_ANDROID_LINK="paired", LAB_ANDROID_SERIALS="test,blocked"), patch.object(android,"adb") as adb:
    devices = b"test device\nblocked unauthorized\nother device\n"
    adb.return_value = devices
    assert "error" in android.monitor({"id":"other"}, {"action":"phones"})
    adb.assert_not_called()
    assert invoke("phones") == {"phones":["test"]}
    reject(action="phoneStart",serial="other")
    token = invoke("phoneStart",serial="test")["session"]
    reject(action="phoneFrame",session="bad")
    from PIL import Image
    import io,base64
    sample=io.BytesIO()
    Image.new("RGB",(32,32),"white").save(sample,format="PNG")
    adb.side_effect = [devices, sample.getvalue()]
    from subprocess import CompletedProcess, TimeoutExpired
    header = b"level page_num block_num par_num line_num word_num left top width height conf text".replace(b" ",b"\t")
    page = b"1 1 0 0 0 0 0 0 32 32 -1 ".replace(b" ",b"\t")
    word = b"5 1 1 1 1 1 8 6 12 3 19.5 123456".replace(b" ",b"\t")
    result = b"\n".join([header,page,word])
    with patch.object(android.subprocess,"run",return_value=CompletedProcess([],0,result)) as run:
        response=invoke("phoneFrame",session=token,mask="1000000000000001")
        assert run.call_args.args[0][:3] == ["tesseract","stdin","stdout"]
        assert run.call_args.kwargs["input"].startswith(b"\x89PNG")
    assert response["maskProtocol"]=="rows16-ocr-v1"
    assert response["session"]==token
    frame=Image.open(io.BytesIO(base64.b64decode(response["image"])))
    assert frame.getpixel((1,1))==(0,0,0) and frame.getpixel((1,30))==(0,0,0) and frame.getpixel((1,15))==(255,255,255)
    assert all(frame.getpixel((x,7))==(0,0,0) for x in range(32))
    assert b"123456" not in base64.b64decode(response["image"])
    for invalid in [None,"0"*16,"a"*16,"1"*15]:
        try: android.protected_frame(sample.getvalue(),invalid)
        except ValueError: continue
        raise AssertionError("Invalid mask allowed")
    adb.assert_called_with("-s","test","exec-out","screencap","-p")
    adb.side_effect = None
    adb.return_value = b""
    reject(action="phoneFrame",session=token)
    adb.return_value = devices
    with patch.object(android.time, "monotonic",return_value=android.sessions["paired"][2]+31):
        reject(action="phoneFrame",session=token)
    for failure in [CompletedProcess([],1,result), CompletedProcess([],0,b""),
                    CompletedProcess([],0,header+b"\n"+page), CompletedProcess([],0,result.replace(b"19.5",b"nan")),
                    CompletedProcess([],0,result.replace(b"12",b"99")), FileNotFoundError(), TimeoutExpired("tesseract",8)]:
        token = invoke("phoneStart",serial="test")["session"]
        adb.side_effect = [devices, sample.getvalue()]
        with patch.object(android.subprocess,"run",side_effect=[failure]):
            try:
                invoke("phoneFrame",session=token,mask="1"+"0"*15)
            except (ValueError, FileNotFoundError, TimeoutExpired):
                assert "paired" not in android.sessions
            else:
                raise AssertionError("OCR failures must stop the session")
        adb.side_effect = None
print("PASS Android monitor offline access, selection, frame routing, disconnect and expiry")
