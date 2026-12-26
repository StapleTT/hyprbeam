"""A game as SDL makes them. The first key takes the mouse, the next one gives it back. Prints what it does, and all movements since.
usage: game.py SECONDS"""
import ctypes, struct, sys, time

sdl = ctypes.CDLL("libSDL3.so.0")
sdl.SDL_CreateWindow.restype = ctypes.c_void_p
sdl.SDL_GetError.restype = ctypes.c_char_p
if not sdl.SDL_Init(0x20):
    sys.exit(sdl.SDL_GetError().decode())
window = ctypes.c_void_p(sdl.SDL_CreateWindow(b"game", 900, 600, ctypes.c_uint64(1)))
event = ctypes.create_string_buffer(128)
holds, right, down = False, 0, 0
end = time.time() + float(sys.argv[1])
while time.time() < end:
    sdl.SDL_GetWindowSurface(window)
    sdl.SDL_UpdateWindowSurface(window)
    while sdl.SDL_PollEvent(event):
        kind = struct.unpack_from("<I", event.raw)[0]
        if kind == 0x400:  # the mouse moved
            by = struct.unpack_from("<ff", event.raw, 36)
            right, down = right + by[0], down + by[1]
        if kind == 0x300:  # a key went down
            holds, right, down = not holds, 0, 0
            sdl.SDL_SetWindowRelativeMouseMode(window, holds)
    print("held" if holds else "free", round(right), round(down), flush=True)
    time.sleep(0.01)
