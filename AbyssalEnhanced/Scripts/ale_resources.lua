-- Runtime references only. No proprietary textures are distributed with ALE.
local C=require('ale_core')
local M={}
local paths={
    sphere='/Game/AGCMC/OreAndGem/Adornment/Widgets/T_JustSphere.T_JustSphere',
    nobleGem='/Game/AGCMC/UIMisc/Texture/T_Icon_NobleCrystal.T_Icon_NobleCrystal',
    crystal='/Game/AGCMC/UIMisc/Texture/T_Icon_Crystal.T_Icon_Crystal',
    facet='/Game/AGCMC/OreAndGem/Adornment/Widgets/T_Hexagon512_Gradient.T_Hexagon512_Gradient',
    ornamentB='/Game/AGCMC/OreAndGem/Adornment/Assets/Textures/Icons/T_Icon_Ornament_B.T_Icon_Ornament_B',
    ornamentC='/Game/AGCMC/OreAndGem/Adornment/Assets/Textures/Icons/T_Icon_Ornament_C.T_Icon_Ornament_C',
    ornamentE='/Game/AGCMC/OreAndGem/Adornment/Assets/Textures/Icons/T_Icon_Ornament_E.T_Icon_Ornament_E',
    whetstone='/Game/AGCMC/OreAndGem/Workbench/Tool/Whetstone/Textures/T_Icon_Whetstone.T_Icon_Whetstone',
    paper='/Game/AGCMC/CharacterAndItem/Codex/Assets/T_Codex_Background_Colorize20_2.T_Codex_Background_Colorize20_2',
    tabFrame='/Game/AGCMC/CharacterAndItem/Codex/Assets/T_Codex_SideTab_Frame.T_Codex_SideTab_Frame',
    selected='/Game/AGCMC/CharacterAndItem/Codex/Assets/T_Codex_ItemSelected_Background.T_Codex_ItemSelected_Background',
    ribbon='/Game/AGCMC/WorkPawns/DisplayCabinetNew/UI/Art/T_AttractionRibbonFrame.T_AttractionRibbonFrame',
    medallion='/Game/AGCMC/OreAndGem/Adornment/Widgets/T_CompMaterial_Frame.T_CompMaterial_Frame',
    ornament='/Game/AGCMC/OreAndGem/Adornment/Assets/Textures/Icons/T_Icon_Ornament_A.T_Icon_Ornament_A',
    journal='/Game/AGCMC/CharacterAndItem/ItemSystem/Textures/T_ItemIcon_FoldedPaper.T_ItemIcon_FoldedPaper',
    tool='/Game/AGCMC/OreAndGem/Workbench/Tool/Sandpaper/T_ItemIcon_Sandpaper.T_ItemIcon_Sandpaper'
}
-- Texture and font references were confirmed by the native UI resource survey.
-- These are references to installed game assets; no proprietary assets are distributed.
local fontPaths={
    body='/Game/InventorySystem/GUI/AveriaSerif.AveriaSerif',
    heading='/Game/AGCMC/UIMisc/Fonts/SourceHanSerifSC-SemiBold_Font.SourceHanSerifSC-SemiBold_Font'
}
-- Revalidate on each use: a game update or garbage collection must not crash the UI.
function M.resolve(s,key)
    local path=paths[key]
    if not path then return nil end
    s.resourceCache=s.resourceCache or {}
    local function valid(o)
        return C.valid(o) and C.scalar(o)=='Texture2D '..path
    end
    local o=s.resourceCache[key]
    if valid(o) then return o,path end
    o=C.try(StaticFindObject,path)
    if not valid(o) and type(LoadAsset)=='function' then o=C.try(LoadAsset,path) end
    if not valid(o) then return nil,path end
    s.resourceCache[key]=o
    return o,path
end
function M.resolveFont(s,key)
    local path=fontPaths[key]
    if not path then return nil end
    s.fontCache=s.fontCache or {}
    local function valid(o) return C.valid(o) and C.scalar(o)=='Font '..path end
    local o=s.fontCache[key]
    if valid(o) then return o,path end
    o=C.try(StaticFindObject,path)
    if not valid(o) and type(LoadAsset)=='function' then o=C.try(LoadAsset,path) end
    if not valid(o) then return nil,path end
    s.fontCache[key]=o
    return o,path
end
return M
