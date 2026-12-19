-- CI-only preview lifecycle. A new selection invalidates even same-ID callbacks.
local M={}
local function valid(id) return type(id)=='string' and id:match('^[%w_]+$')~=nil end
function M.new(display)
    local generation,active=0,nil
    local p={}
    function p:select(id,evidence)
        generation=generation+1
        active=nil
        display(nil)
        if not valid(id) or not evidence or evidence.id~=id or evidence.discovered~=true
            or evidence.cut~='RoundBrilliant' then return nil end
        active={generation=generation,id=id,cut=evidence.cut}
        return active
    end
    function p:publish(frame)
        if not active or not frame or frame.owner~=active or frame.generation~=generation
            or frame.id~=active.id or frame.cut~=active.cut or frame.target~='private' then return false end
        display(frame)
        return true
    end
    return p
end
-- Check loaded resources on a transient unregistered component. No scene, shared
-- camera, inventory or save is changed. A calibration cut is not an owned item.
function M.calibrate(id)
    local C=require('ale_core')
    assert(id=='Amethyst' or id=='Citrine','Unexpected calibration selection')
    local function loaded(suffix)
        local path='/Game/AGCMC/OreAndGem/'..suffix..'.'..suffix:match('([^/]+)$')
        local obj=StaticFindObject(path)
        assert(C.valid(obj),'Missing '..path)
        return obj
    end
    local mesh=loaded('Meshes/Cuts/SM_Cut_RoundBrilliant')
    local material=loaded('Material/MI_'..id)
    local class=StaticFindObject('/Script/Engine.StaticMeshComponent')
    local outer=StaticFindObject('/Engine/Transient')
    assert(C.valid(class) and C.valid(outer),'No transient component context')
    local component=StaticConstructObject(class,outer)
    assert(C.valid(component),'Component construction failed')
    component:SetStaticMesh(mesh)
    component:SetMaterial(0,material)
    local actual=C.scalar(C.get(component,'StaticMesh'))
    local surface=C.scalar(component:GetMaterial(0))
    assert(actual==mesh:GetFullName() and surface==material:GetFullName(),'Specimen binding mismatch')
    return {id=id,mesh=actual,material=surface,rendered=false}
end
return M
