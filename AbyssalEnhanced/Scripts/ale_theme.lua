-- Shared linear colours; construct fresh SlateColor structs at the Unreal boundary.
local M={
    panel={R=0.035,G=0.027,B=0.021,A=0.98},
    text={R=0.92,G=0.93,B=0.96,A=1},
    accent={R=0.90,G=0.76,B=0.47,A=1},
    button={R=0.18,G=0.15,B=0.11,A=1},
    ink={R=0.025,G=0.025,B=0.025,A=1},
    menuText={R=0.92,G=0.93,B=0.96,A=1}
}
function M.slate(c)
    return {SpecifiedColor={R=c.R,G=c.G,B=c.B,A=c.A},ColorUseRule=0}
end
return M
