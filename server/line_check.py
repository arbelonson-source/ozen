import asyncio
import time


BRIDGE_AUDIO = "8 kHz audio"
READY = f"The line is signed in ({BRIDGE_AUDIO}) and Apple is reachable."


class LineCheck:
    def __init__(self, line, push):
        self.line = line
        self.push = push
        self.status = {"line": False, "push": False, "message": "Checking calls.", "checked": None}

    async def check(self, line_problem=None):
        try:
            problem = await self.push.check() if self.push else "No push key is set up. Add the Apple push key in the private calls folder."
        except Exception:
            problem = "Cannot check push. Check the push settings and internet connection."
        line = self.line
        signed_in = bool(line and line.sip and not line.sip.is_closing()
                         and line.valid_until > asyncio.get_running_loop().time())
        messages = []
        if not signed_in or line_problem:
            messages.append(line_problem or "The home computer is not signed in to the phone line.")
        if problem:
            messages.append(problem)
        self.status = {"line": signed_in, "push": not problem,
                       "message": " ".join(messages) or READY,
                       "checked": int(time.time())}
        return self.status

    async def run(self):
        while True:
            await self.check()
            await asyncio.sleep(180)
