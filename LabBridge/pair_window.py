import json, sys, time
import tkinter as tk
import qrcode

def make_qr(ticket):
    data = {k: ticket[k] for k in ("version","address","id","secret","expires")}
    qr = qrcode.QRCode(box_size=6,border=4)
    qr.add_data("faded-bridge-v1:" + json.dumps(data,separators=(",",":")))
    qr.make()
    return qr

def show(ticket):
    qr = make_qr(ticket)
    root = tk.Tk()
    root.title("FadedAI-parring")
    tk.Label(root,text="Scan med FadedAI Test",font=("Segoe UI",18)).pack(pady=8)
    photo = tk.PhotoImage(data=qr.make_image().get_image().convert("RGB")._repr_png_(),format="png")
    tk.Label(root,image=photo).pack()
    tk.Label(root,text=ticket["address"]).pack()
    code = ticket["code"]
    tk.Label(root,text=" ".join(code[i:i+4] for i in range(0,len(code),4)),font=("Consolas",13)).pack()
    timer=tk.Label(root)
    timer.pack(pady=10)
    def tick():
        left=int(ticket["expires"]-time.time())
        if left <= 0:
            root.destroy()
            return
        timer.config(text=f"Engangskode · {left//60}:{left%60:02d} tilbage · Del ikke koden")
        root.after(1000,tick)
    tick()
    root.mainloop()

if __name__=="__main__":
    show(json.load(sys.stdin))
