// The helper executable. S7 turns it into an accessory app (no Dock icon)
// that speaks the stdio protocol and wires ToteCore together. Until then it
// exits at once, so nothing that starts it by mistake hangs.
import ToteCore
import ToteUI
