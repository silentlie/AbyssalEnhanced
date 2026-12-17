-- Artisan's Lapidary palette. Unreal uses linear RGB; source tokens use sRGB.
local function rgb(hex)
    local function linear(n) n=n/255; return n<=0.04045 and n/12.92 or ((n+0.055)/1.055)^2.4 end
    return {R=linear(tonumber(hex:sub(1,2),16)),G=linear(tonumber(hex:sub(3,4),16)),B=linear(tonumber(hex:sub(5,6),16)),A=1}
end
local M={
    panel=rgb('29211E'), brass=rgb('B68C4E'), parchment=rgb('D9C29E'),
    paperRow=rgb('C5A77E'), detail=rgb('302522'), text=rgb('F0DFC1'),
    accent=rgb('E9C481'), button=rgb('695341'), selected=rgb('593B61'),
    ink=rgb('29211E'), menuText=rgb('F0DFC1'), muted=rgb('5C4938'), white=rgb('FFFFFF'), pressedTint=rgb('E7E1D9'),
    outline=rgb('9D7948'), highlight=rgb('F2D69C'),
    field=rgb('EEE0C6'), fieldHover=rgb('F5E8CE'), fieldPressed=rgb('D8BD94'),
    reportLabel=rgb('D9C5A6'), technical=rgb('CDBCA5')
}
function M.slate(c)
    return {SpecifiedColor={R=c.R,G=c.G,B=c.B,A=c.A},ColorUseRule=0}
end
return M
