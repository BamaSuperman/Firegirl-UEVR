-- V47: suspend water visual work between hose uses.
-- V46: reduce idle discovery and record first-person engine tick intervals.
-- V42: character facing and copy retries.
-- V41: impact artwork and enemy visibility test.
-- V38: hold R3 for 0.8 seconds and release to switch between native UEVR and first person.
-- Firegirl v16: all-enemy/water billboards + camera menu-guard correction.
-- Reset all older test scripts before loading this single file.
local rig={first_person=true,clock=0,sign=1,peek=false,calibrations=0,active=false,x=0,y=0,z=0}

do
-- Firegirl first-person camera TEST v3.
-- Render-only camera override; no movement, water, or flame changes.
-- Remove any manual UObjectHook camera attachment before loading.
-- Click and release the right stick (R3) to turn 180 degrees.
-- Original movement bindings remain unchanged.
local VIEW_YAW = 0
local LOOK_RATE=55 -- Degrees per second at full right-stick deflection.
local LOOK_LIMIT=65
local LOOK_DEADZONE=0.18
rig.look_pitch=0
local look_axis=0
local look_input_time=-100
local EYE_HEIGHT = 45
local cached = nil
local saved = {}
local failed = false -- Render errors are retried, not permanently latched.
local retry_at=0
local camera_stage="starting"
local error_count=0
local last_error_report=-100
local needs_recovery=false
local seen_player_context=nil
local settle_until=0
local elapsed = 1
UEVR_UObjectHook.activate()
local function log(s)
    print("[FGCamera] "..s)
    pcall(function() fs.write("firegirl_camera_status.txt",s) end)
end
local function valid(o)
    if o==nil then return false end
    local ok,exists=pcall(function() return UEVR_UObjectHook.exists(o) end)
    return ok and exists
end
local function restore()
    for _, entry in ipairs(saved) do
        if valid(entry.obj) then
            pcall(function()
                entry.obj:call("SetHiddenInGame",entry.hidden,false)
            end)
        end
    end
    saved = {}
end
local function hide(obj)
    if not valid(obj) then return end
    saved[#saved+1] = {obj=obj, hidden=obj:get_property("bHiddenInGame")}
    obj:call("SetHiddenInGame",true,false)
end

-- Leave the original camera/input alone behind native game menus.
local ui_next=-1
local ui_menu=false
local last_ui_message=nil
local ui_history={}
-- Keep recent transitions across script reloads and return to the firehouse.
pcall(function()
    local previous=fs.read("firegirl_ui_history.txt")
    if type(previous)=="string" and #previous>0 then
        ui_history[1]=previous:sub(-20000)
    end
end)
local function record_ui(message)
    ui_history[#ui_history+1]=message
    while #ui_history>60 do table.remove(ui_history,1) end
    pcall(function() fs.write("firegirl_ui_history.txt",table.concat(ui_history,"\n\n")) end)
end
record_ui("--- V16 camera recovery diagnostics loaded ---")
local function menu_active(pawn)
    if rig.clock<ui_next then return ui_menu end
    ui_next=rig.clock+0.25
    local reasons,widgets={},{}
    local cursor_visible=false
    local pc=uevr.api:get_player_controller(0)
    if valid(pc) then
        local ok,cursor=pcall(function() return pc:get_property("bShowMouseCursor") end)
        cursor_visible=ok and cursor==true
        -- Cursor visibility alone is not a menu. Gameplay sequences may
        -- enable it while a mission is still running. Use pause/widgets below.
    end
    local gs=uevr.api:find_uobject("Object /Script/Engine.Default__GameplayStatics")
    if gs then
        local ok,paused=pcall(function() return gs:call("IsGamePaused",pawn) end)
        if ok and paused==true then reasons[#reasons+1]="game paused" end
    end
    local wc=uevr.api:find_uobject("Class /Script/UMG.UserWidget")
    if wc then
        for _,w in ipairs(UEVR_UObjectHook.get_objects_by_class(wc)) do
            pcall(function()
                if not valid(w) or not w:call("IsInViewport") then return end
                local v=w:call("GetVisibility")
                if v==1 or v==2 then return end
                local n=w:get_class():get_short_name()
                widgets[#widgets+1]=n
                local low=n:lower()
                -- These are transition/report screens, not live gameplay.
                if n=="Loading_C" or n=="ReportWidget_C" then
                    reasons[#reasons+1]="transition/report widget "..n
                end
                for _,word in ipairs({"menu","pause","title","options","settings","savegame","loadgame","gameover","results"}) do
                    if low:find(word,1,true) then
                        reasons[#reasons+1]="visible widget "..n
                        break
                    end
                end
            end)
        end
    end
    ui_menu=#reasons>0
    rig.menu=ui_menu
    local ui_message=(ui_menu and "Native camera/menu input; " or "Gameplay camera; ")..
        table.concat(reasons,"; ").."\nMouse cursor="..tostring(cursor_visible)..
        "\nViewport widgets: "..table.concat(widgets,", ")
    if ui_message~=last_ui_message then
        last_ui_message=ui_message
        pcall(function() fs.write("firegirl_ui_status.txt",ui_message) end)
        record_ui("Script time="..string.format("%.2f",rig.clock)..
            "\nPawn="..pawn:get_full_name().."\n"..ui_message)
    end
    return ui_menu
end

local function update()
    rig.active=false
    camera_stage="get local pawn"
    local pawn = uevr.api:get_local_pawn(0)
    if not valid(pawn) or not pawn:get_full_name():find("BP_FireGirl_C",1,true) then
        cached = nil
        rig.active=false
        rig.menu=true
        seen_player_context=nil
        pcall(restore)
        return
    end
    camera_stage="check player/world context"
    local level=pawn:get_outer()
    if not valid(level) then return end
    local world=level:get_outer()
    if not valid(world) then return end
    local context=tostring(world:get_address())..":"..tostring(pawn:get_address())
    if context~=seen_player_context then
        pcall(restore)
        cached=nil
        seen_player_context=context
        settle_until=rig.clock+0.75
        ui_next=-1
        record_ui("V21 player/world changed; suspend gameplay updates for 0.75 seconds; "..pawn:get_full_name())
    end
    local map=world:get_short_name()
    if map=="FireGirl_Level_HighWay" or map=="FireGirl_Level_HighWayBack" then
        rig.menu=true
        if cached then restore();cached=nil end
        return
    end
    if rig.clock<settle_until then
        rig.menu=true
        return
    end
    camera_stage="scan menu state"
    -- Registry enumeration can throw while doorway actors/widgets retire.
    -- Keep the last known UI classification for this poll instead of
    -- abandoning the camera. Genuine loading/report guards remain intact.
    local menu_ok,is_menu=pcall(menu_active,pawn)
    if not menu_ok then
        is_menu=ui_menu
        record_ui("UI scan retry; keeping prior state: "..tostring(ui_menu))
    end
    rig.menu=is_menu
    if is_menu or not rig.first_person then
        cached=nil
        restore()
        return
    end
    camera_stage="read pawn identity"
    local id = pawn:get_address()
    if not cached or cached.id ~= id then
        restore()
        cached = nil
        camera_stage="get player sprite/root"
        local sprite = pawn:get_property("Sprite")
        if not valid(sprite) then return end
        local root = sprite:get_property("AttachParent")
        if not valid(root) then return end
        local cls = uevr.api:find_uobject("Class /Script/Engine.ActorComponent")
        if cls == nil then error("ActorComponent class unavailable") end
        camera_stage="hide player artwork"
        for _, obj in ipairs(UEVR_UObjectHook.get_objects_by_class(cls)) do
            pcall(function()
                if not valid(obj) then return end
                local outer=obj:get_outer()
                if not valid(outer) or outer:get_address()~=id then return end
                local n=obj:get_short_name()
                if n=="Sprite0" or n=="WaterTankSpriteLeft" or n=="WaterTankSpriteRight" then hide(obj) end
            end)
        end
        cached = {id=id, root=root}
        log("Attached camera test to "..pawn:get_full_name().."; yaw="..VIEW_YAW.."; eye height="..EYE_HEIGHT)
    end
    if valid(cached.root) then
        -- Root capsule has no parent; its RelativeLocation is world location.
        camera_stage="read player root location"
        local p = cached.root:get_property("RelativeLocation")
        cached.x, cached.y, cached.z = p.X, p.Y, p.Z + EYE_HEIGHT
        rig.x,rig.y,rig.z=cached.x,cached.y,cached.z
        rig.active=true
    else
        cached = nil
        rig.active=false
    end
end


-- Shared controls. Turn/peek never alter the walking-facing sign accidentally.
local left_down,right_down=false,false
local left_candidate,right_candidate=false,false
local left_started,right_started=0,0
local MODE_HOLD=0.8
local ignore_until_release=false
uevr.sdk.callbacks.on_pre_engine_tick(function(_,dt)
    local elapsed=math.max(0,dt or 0)
    rig.clock=rig.clock+elapsed
    if rig.active and not rig.menu and rig.clock-look_input_time<=0.2 then
        rig.look_pitch=math.max(-LOOK_LIMIT,math.min(LOOK_LIMIT,
            rig.look_pitch+look_axis*LOOK_RATE*math.min(0.05,elapsed)))
    end
end)
uevr.sdk.callbacks.on_xinput_get_state(function(_,index,state)
    if index~=0 or state==nil then return end
    local b=state.Gamepad.wButtons
    local left=math.floor(b/64)%2==1
    local right=math.floor(b/128)%2==1
    if rig.menu or rig.choice or uevr.params.functions.is_drawing_ui() then
        ignore_until_release=left or right
        look_axis=0
        left_down,right_down=false,false
        left_candidate,right_candidate=false,false
        return
    end
    if ignore_until_release then
        ignore_until_release=left or right
        return
    end
    if rig.active and rig.first_person then
        local value=math.max(-1,math.min(1,(state.Gamepad.sThumbRY or 0)/32767))
        if math.abs(value)<=LOOK_DEADZONE then look_axis=0
        else
            look_axis=(value<0 and -1 or 1)*(math.abs(value)-LOOK_DEADZONE)/(1-LOOK_DEADZONE)
        end
        look_input_time=rig.clock
        -- Consume the physical vertical stick here. The later hand callback
        -- supplies the game's hose aim during spraying. Menus remain native.
        state.Gamepad.sThumbRY=0
    else look_axis=0 end
    if left and not left_down then
        left_started=rig.clock
        left_candidate=rig.active and not right
    end
    if right and not right_down then
        right_started=rig.clock
        right_candidate=not left and (rig.active or not rig.first_person)
    end
    if left and right then left_candidate,right_candidate=false,false end
    if not left and left_down then
        if left_candidate then
            if rig.clock-left_started>=0.7 then
                rig.calibrations=rig.calibrations+1
                rig.peek=false
                rig.look_pitch=0
                look_axis=0
            else rig.peek=not rig.peek end
        end
        left_candidate=false
    end
    if not right and right_down then
        if right_candidate and rig.clock-right_started>=MODE_HOLD then
            rig.first_person=not rig.first_person
            rig.active=false
            rig.peek=false
            look_axis=0
            look_input_time=-100
        elseif right_candidate and rig.active and rig.first_person then
            rig.sign=-rig.sign
            rig.peek=false
        end
        right_candidate=false
    end
    left_down,right_down=left,right
end)

local function recover_camera(kind,err)
    error_count=error_count+1
    needs_recovery=true
    cached=nil
    rig.active=false
    failed=false
    retry_at=rig.clock+0.25
    ui_next=-1
    -- Restore best-effort; a stale object during cleanup must not escape.
    pcall(restore)
    if rig.clock-last_error_report>=2 then
        last_error_report=rig.clock
        local s="Camera retry; "..kind.."; stage="..camera_stage..
            "; errors="..error_count.."; "..tostring(err)
        record_ui(s)
        log(s)
    end
end
uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
    if rig.clock<retry_at then return end
    VIEW_YAW = rig.peek and -90 or (rig.sign==1 and 0 or 180)
    local ok,err=pcall(update)
    if not ok then recover_camera("update",err)
    elseif needs_recovery and rig.active then
        needs_recovery=false
        local s="Camera recovered automatically; errors="..error_count..
            "; time="..string.format("%.2f",rig.clock)
        record_ui(s)
        log(s)
    end
end)
-- Pre-offset runs before UEVR adds headset/eye transforms, preserving stereo and head tracking.
uevr.sdk.callbacks.on_pre_calculate_stereo_view_offset(function(_,_,_,pos,rot)
    if not rig.active or not cached or cached.x == nil or failed then return end
    local ok, err = pcall(function()
        pos.x, pos.y, pos.z = cached.x, cached.y, cached.z
        -- UEVR passes rotation as Vector3: x=pitch, y=yaw, z=roll.
        rot.x, rot.y, rot.z = rig.look_pitch, VIEW_YAW, 0
    end)
    if not ok then
        camera_stage="apply stereo view offset"
        recover_camera("render view",err)
    end
end)
uevr.sdk.callbacks.on_script_reset(function()
    cached=nil
    restore()
end)
log("Loaded; waiting for Firegirl. Movement and effects unchanged.")

end

do
-- Firegirl right-hand position + pitch aiming TEST v8.
-- Maps right-controller elevation to the existing right-stick vertical axis.
-- Moves WaterOrigin to hand height/reach in the game plane. No auto-fire or collision changes.
-- Faces water artwork toward the first-person eye position.
-- Keep the camera script loaded. Reset scripts removes the input callback.
local MAX_TILT = 60
local INVERT = false
local axis, pitch, elapsed = 0,0,0
local horizontal_axis=32767
local ready, failed = false,false
local hose_requested=false
local position, rotation
local vr = uevr.params.vr

-- Calibration identifies the pointing ray without assuming controller-local axes.
local baseline, calibrate = nil, false
local l3_down, l3_candidate = false, false
local head_position, head_rotation
local function rotate(q,v)
    local tx=2*(q.y*v.z-q.z*v.y)
    local ty=2*(q.z*v.x-q.x*v.z)
    local tz=2*(q.x*v.y-q.y*v.x)
    return {x=v.x+q.w*tx+q.y*tz-q.z*ty,
            y=v.y+q.w*ty+q.z*tx-q.x*tz,
            z=v.z+q.w*tz+q.x*ty-q.y*tx}
end
local function normalized(q)
    local n=math.sqrt(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w)
    return {x=q.x/n,y=q.y/n,z=q.z/n,w=q.w/n}
end

local function log(s)
    print("[FGAim] "..s)
    pcall(function() fs.write("firegirl_handaim_status.txt",s) end)
end
local function valid(o) return o~=nil and UEVR_UObjectHook.exists(o) end
local function read(o,k)
    local ok,v=pcall(function() return o:get_property(k) end)
    if ok then return tostring(v) end
    return "<unavailable>"
end

-- Position tracking: map real hand height and reach into the game's X/Z plane.
local reference_forward=nil
local seen_calibration=0
local view_sign=1
local r3_down,r3_candidate=false,false
local nozzle=nil
local desired=nil
-- Cosmetic barrel and front coupling. Measurements are in world units.
local barrel = {parts={}, visible=false}
local hose_art_names={"FiringHoseLeft","FiringHoseRight"}
local hidden_hose_art={}
local function restore_hose_art()
    for _,record in pairs(hidden_hose_art) do
        pcall(function()
            if valid(record.obj) and record.changed then
                record.obj:call("SetHiddenInGame",false,false)
            end
        end)
    end
    hidden_hose_art={}
end
local function hide_hose_art(pawn)
    for _,name in ipairs(hose_art_names) do
        local record=hidden_hose_art[name]
        if not record or not valid(record.obj) then
            local obj=pawn:get_property(name)
            if valid(obj) then
                record={obj=obj,changed=false,original=obj:get_property("bHiddenInGame")}
                hidden_hose_art[name]=record
            else
                record=nil
            end
        end
        if record and record.obj:get_property("bHiddenInGame")==false then
            record.obj:call("SetHiddenInGame",true,false)
            record.changed=record.original==false
        end
    end
end
local function clear_barrel()
    restore_hose_art()
    for _,part in ipairs(barrel.parts) do
        pcall(function()
            if valid(part.obj) then part.obj:call("K2_DestroyComponent",part.obj) end
        end)
    end
    barrel = {parts={}, visible=false}
end
local function hide_barrel()
    if not barrel.visible then return end
    restore_hose_art()
    for _,part in ipairs(barrel.parts) do
        if valid(part.obj) then part.obj:call("SetVisibility",false,false) end
    end
    barrel.visible=false
end
local function build_barrel(pawn)
    local cls=uevr.api:find_uobject("Class /Script/Engine.StaticMeshComponent")
    local mesh=uevr.api:find_uobject("StaticMesh /Engine/BasicShapes/Cylinder.Cylinder")
    local cylinder=valid(mesh)
    local diameter=100
    if not cylinder then
        mesh=uevr.api:find_uobject("StaticMesh /Engine/EngineMeshes/Sphere.Sphere")
        diameter=320
        if not valid(mesh) then
            mesh=uevr.api:find_uobject("StaticMesh /Engine/BasicShapes/Sphere.Sphere")
            diameter=100
        end
    end
    assert(valid(mesh) and cls,"no resident nozzle mesh or component class")
    local material=uevr.api:find_uobject("Material /Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial")
    for _,spec in ipairs({
        -- Raised bands follow the silhouette of the original side-view art.
        {center=5,length=17,width=5.5,color={R=.53,G=.48,B=.32,A=1}},
        {center=-2.7,length=1.4,width=6.0,color={R=.035,G=.031,B=.025,A=1}},
        {center=3.2,length=1.5,width=6.0,color={R=.035,G=.031,B=.025,A=1}},
        {center=9.8,length=1.4,width=6.7,color={R=.035,G=.031,B=.025,A=1}},
        {center=12,length=3.5,width=6.6,color={R=.69,G=.62,B=.41,A=1}},
        -- One outward-facing lever. A slight upward offset keeps it visible from above.
        {center=5.4,length=4.4,width=1.4,side=2.55,up=1.1,color={R=.82,G=.025,B=.018,A=1}}
    }) do
        local obj=uevr.api:add_component_by_class(pawn,cls,false)
        assert(valid(obj),"nozzle component creation failed")
        barrel.parts[#barrel.parts+1]={obj=obj,center=spec.center,side=spec.side or 0,up=spec.up or 0}
        obj:call("SetVisibility",false,false)
        obj:call("SetCollisionEnabled",0)
        obj:call("SetCastShadow",false)
        obj:call("SetStaticMesh",mesh)
        assert(valid(obj:get_property("StaticMesh")),"nozzle mesh assignment failed")
        obj:call("SetWorldScale3D",{X=spec.width/diameter,Y=spec.width/diameter,Z=spec.length/diameter})
        if valid(material) then
            local mid=obj:call("CreateDynamicMaterialInstance",0,material,"")
            if valid(mid) then mid:call("SetVectorParameterValue","Color",spec.color) end
        end
    end
end
local function update_barrel(pawn,angle)
    if barrel.owner~=pawn:get_address() then
        clear_barrel()
        barrel.owner=pawn:get_address()
    end
    if barrel.failed then return end
    local ok,err=pcall(function()
        if #barrel.parts==0 then build_barrel(pawn) end
        local t=math.rad(angle)
        for _,part in ipairs(barrel.parts) do
            -- UE positive pitch raises local X. Aim the mesh's local Z down the jet.
            part.obj:call("K2_SetWorldRotation",{Pitch=angle-90,Yaw=view_sign==1 and 0 or 180,Roll=0},false,{},true)
            part.obj:call("K2_SetWorldLocation",{X=desired.X+view_sign*(math.cos(t)*part.center-math.sin(t)*part.up),
                Y=desired.Y+view_sign*part.side,Z=desired.Z+math.sin(t)*part.center+math.cos(t)*part.up},false,{},true)
            if not barrel.visible then part.obj:call("SetVisibility",true,false) end
        end
        barrel.visible=true
        if not barrel.art_error then
            local matched,reason=pcall(hide_hose_art,pawn)
            if not matched then
                restore_hose_art()
                barrel.art_error=true
                print("[FGNozzle] Original hose artwork: "..tostring(reason))
            end
        end
    end)
    if not ok then
        clear_barrel()
        barrel.owner=pawn:get_address()
        barrel.failed=true
        print("[FGNozzle] "..tostring(err))
    end
end

local function restore_nozzle()
    if not pcall(hide_barrel) then clear_barrel() end
    if nozzle and valid(nozzle.obj) then
        pcall(function() nozzle.obj:call("K2_SetRelativeLocation",nozzle.saved,false,{},true) end)
    end
    nozzle=nil
    desired=nil
end
local function set_nozzle()
    if nozzle and desired and valid(nozzle.obj) then
        nozzle.obj:call("K2_SetWorldLocation",desired,false,{},true)
    end
end
local function update_nozzle(pawn)
    local origin=pawn:get_property("WaterOrigin")
    if not valid(origin) then return end
    if not nozzle or nozzle.obj:get_address()~=origin:get_address() then
        restore_nozzle()
        local location=origin:get_property("RelativeLocation")
        nozzle={obj=origin,saved={X=location.X,Y=location.Y,Z=location.Z}}
    end
    local sprite=pawn:get_property("Sprite")
    if not valid(sprite) then return end
    local root=sprite:get_property("AttachParent")
    if not valid(root) then return end
    vr.get_pose(vr.get_hmd_index(),head_position,head_rotation)
    local dx=position.x-head_position.x
    local dy=position.y-head_position.y
    local dz=position.z-head_position.z
    -- Approximate UE4 scale for this test: 100 world units per real meter.
    local reach=100*(dx*reference_forward.x+dz*reference_forward.z)
    local height=100*dy
    reach=math.max(-20,math.min(100,reach))
    height=math.max(-100,math.min(100,height))
    local p=root:get_property("RelativeLocation")
    desired={X=p.X+view_sign*reach,Y=p.Y,Z=p.Z+45+height}
    set_nozzle()
    return true
end


-- Water billboard test: rotate only BP_HoseWater's collision-free PaperFlipbook child.
-- Its parent Collision component, projectile movement and WaterOrigin are untouched.
local roll_up=nil
local wrist_roll=0
local water_report_timer=0
local water_visuals={}
rig.water_recent_until=-1
local roll_timer=0
local roll_failed=false

local axis_lines={"Water visual axis diagnostic v2"}
local axis_seen={}
local axis_count=0
local function axis_note(s)
    if #axis_lines<400 then axis_lines[#axis_lines+1]=tostring(s) end
end
local function axis_value(obj,key)
    local ok,value=pcall(function()
        if obj:get_class():find_property(key)==nil then return "<absent>" end
        local v=obj:get_property(key)
        if v==nil then return "nil" end
        if type(v)=="number" or type(v)=="boolean" or type(v)=="string" then return tostring(v) end
        local x,y=pcall(function() return "X="..tostring(v.X).." Y="..tostring(v.Y).." Z="..tostring(v.Z) end)
        if x and not y:find("X=nil",1,true) then return y end
        return tostring(v)
    end)
    return ok and value or "<unreadable>"
end
local function inspect_water_axis(obj,owner)
    local ok,err=pcall(function()
        local flip=obj:get_property("SourceFlipbook")
        if not valid(flip) then return end
        local name=flip:get_full_name()
        if axis_seen[name] or axis_count>=8 then return end
        axis_seen[name]=true
        axis_count=axis_count+1
        axis_note("FLIPBOOK "..name)
        axis_note("VISUAL "..obj:get_full_name())
        axis_note("Scale "..axis_value(obj,"RelativeScale3D"))
        local r=obj:get_property("RelativeRotation")
        axis_note("Original rotation Pitch="..r.Pitch.." Yaw="..r.Yaw.." Roll="..r.Roll)
        local movement=owner:get_property("ProjectileMovement")
        if valid(movement) then axis_note("Projectile velocity "..axis_value(movement,"Velocity")) end
        local frame=nil
        local cls=flip:get_class()
        if cls:find_function("GetSpriteAtFrame") then frame=flip:call("GetSpriteAtFrame",0)
        elseif cls:find_function("GetSpriteAtTime") then frame=flip:call("GetSpriteAtTime",0,false) end
        if valid(frame) then
            axis_note("SPRITE "..frame:get_full_name())
            for _,key in ipairs({"SourceDimension","BakedSourceDimension","PixelsPerUnrealUnit","SourceUV","BakedSourceUV","PivotMode","CustomPivotPoint"}) do
                axis_note("  "..key.." = "..axis_value(frame,key))
            end
        else axis_note("Sprite frame not exposed through queried functions.") end
        fs.write("firegirl_water_axis_report.txt",table.concat(axis_lines,"\n"))
    end)
    if not ok then
        axis_note("Diagnostic error: "..tostring(err))
        pcall(function() fs.write("firegirl_water_axis_report.txt",table.concat(axis_lines,"\n")) end)
    end
end

local function dot(a,b) return a.x*b.x+a.y*b.y+a.z*b.z end
local function cross(a,b)
    return {x=a.y*b.z-a.z*b.y,y=a.z*b.x-a.x*b.z,z=a.x*b.y-a.y*b.x}
end
-- V33: three animated faces approximating a semicircular sheet.
-- The original is the center face; two collision-free wings carry the same
-- native animation/material. No sphere meshes or imported assets required.
local curve_live=0
local CURVE_LIMIT=48 -- At most 96 extra components; flat fallback above cap.
local round_count,round_fallbacks=0,0
local round_last_error="none"
local curve_angles={-60,60}
local function restore_round(e)
    local s=e.round_saved
    if not s then return end
    e.round_saved=nil
    e.rounded=false
    if s.counted then curve_live=math.max(0,curve_live-1) end
    for _,wing in ipairs(s.wings) do
        -- Engine may already have destroyed children with their projectile.
        if valid(wing.obj) then pcall(function() wing.obj:call("K2_DestroyComponent",wing.obj) end) end
    end
    pcall(function()
        if valid(e.obj) then e.obj:call("SetRelativeScale3D",s.scale) end
    end)
end
local OPEN_TIME=0.55 -- Estimated expansion time; this is not per-pixel geometry.
local function opening_at(time)
    local t=math.max(0,math.min(1,(time or 0)/OPEN_TIME))
    local growth=t*t*(3-2*t)
    return 0.06+0.94*growth,growth
end
local function source_visible(e)
    return e.obj:get_property("bVisible") and not e.obj:get_property("bHiddenInGame")
        and not e.owner:get_property("bHidden")
end
local function position_wing(s,wing,time)
    local opening=opening_at(time)
    local theta=math.rad(wing.angle)
    local radius=s.chord_radius*opening
    wing.obj:call("K2_SetRelativeLocation",{X=radius*math.sin(theta)/s.fraction,
        Y=radius*(1-math.cos(theta)),Z=0},false,{},true)
end
local function make_round(e)
    if curve_live>=CURVE_LIMIT then error("curve budget reached; visible flat fallback") end
    local cls=uevr.api:find_uobject("Class /Script/Paper2D.PaperFlipbookComponent")
    if cls==nil then error("PaperFlipbookComponent unavailable") end
    local scale=e.obj:get_property("RelativeScale3D")
    local art=e.obj:get_property("SourceFlipbook")
    if not valid(art) then error("native water flipbook unavailable") end
    local s={scale={X=scale.X,Y=scale.Y,Z=scale.Z},wings={},frames=0,
        art_address=art:get_address(),counted=false}
    e.round_saved=s -- Register early so partial setup can be rolled back.
    -- Exported hose frames are 96px at .5px/UU = 192 UU across. Read the
    -- asset when available, retaining that verified size as a fallback.
    local width=192
    pcall(function()
        local frame=art:call("GetSpriteAtFrame",0)
        local dimensions=frame:get_property("BakedSourceDimension")
        local ppu=frame:get_property("PixelsPerUnrealUnit")
        if type(dimensions.X)=="number" and type(ppu)=="number" and ppu>0 then
            width=dimensions.X/ppu
        end
    end)
    local radius=width/math.pi
    local fraction=1/math.pi -- Chord of each 60-degree face divided by width.
    local chord_radius=radius*math.cos(math.rad(30))
    s.chord_radius=chord_radius;s.fraction=fraction
    local source_time=e.obj:call("GetPlaybackPosition")
    local material=e.obj:call("GetMaterial",0)
    local color=e.obj:call("GetSpriteColor")
    for _,angle in ipairs(curve_angles) do
        local wing=uevr.api:add_component_by_class(e.owner,cls,false)
        if wing==nil then error("could not create curved spray wing") end
        local record={obj=wing,angle=angle};s.wings[#s.wings+1]=record
        wing:call("SetVisibility",false,false)
        wing:call("SetCollisionEnabled",0)
        wing:call("SetCastShadow",false)
        wing:call("SetFlipbook",art)
        if valid(material) then wing:call("SetMaterial",0,material) end
        local _,growth=opening_at(source_time)
        wing:call("SetSpriteColor",{R=color.R,G=color.G,B=color.B,A=color.A*(0.15+0.85*growth)})
        wing:call("SetLooping",false)
        wing:call("Stop")
        local attached=wing:call("K2_AttachToComponent",e.obj,"",0,0,0,false)
        if attached==false then error("could not attach curved spray wing") end
        local theta=math.rad(angle)
        -- Child inherits the center's compressed X scale: compensate its
        -- local translation, so the three chords meet at their endpoints.
        position_wing(s,record,source_time)
        if type(source_time)=="number" then wing:call("SetPlaybackPosition",source_time,false) end
        wing:call("K2_SetRelativeRotation",{Pitch=0,Yaw=angle,Roll=0},false,{},true)
        wing:call("SetRelativeScale3D",{X=1,Y=1,Z=1})
        wing:call("SetHiddenInGame",false,false)
    end
    e.obj:call("SetRelativeScale3D",{X=scale.X*fraction,Y=scale.Y,Z=scale.Z})
    s.counted=true
    curve_live=curve_live+1
    e.rounded=true
    round_count=round_count+1
end
local function sync_curve(e)
    local s=e.round_saved
    if not s then return false end
    s.frames=s.frames+1
    local art=e.obj:get_property("SourceFlipbook")
    if not valid(art) then return false end
    local address=art:get_address()
    local time=e.obj:call("GetPlaybackPosition")
    local color=e.obj:call("GetSpriteColor")
    local visible=source_visible(e)
    if not visible then
        -- Hidden native water can remain allocated until later GC. Release
        -- its wings now instead of occupying the render budget invisibly.
        restore_round(e)
        return true
    end
    local _,growth=opening_at(time)
    local wing_color={R=color.R,G=color.G,B=color.B,A=color.A*(0.15+0.85*growth)}
    for _,wing in ipairs(s.wings) do
        if not valid(wing.obj) then
            if s.frames>4 then return false end
        else
            if address~=s.art_address then wing.obj:call("SetFlipbook",art) end
            if type(time)=="number" then wing.obj:call("SetPlaybackPosition",time,false) end
            position_wing(s,wing,time)
            wing.obj:call("SetSpriteColor",wing_color)
            wing.obj:call("SetHiddenInGame",not visible,false)
            wing.obj:call("SetVisibility",visible,false)
        end
    end
    s.art_address=address
    return true
end
local function restore_water_visuals()
    for _,e in pairs(water_visuals) do
        restore_round(e)
        if valid(e.obj) then pcall(function()
            e.obj:call("K2_SetRelativeRotation",e.saved,false,{},true)
            e.obj:call("SetCastShadow",e.shadow)
        end) end
    end
    water_visuals={}
end
local function measure_roll(q,pointing)
    if not roll_up then return 0 end
    local actual_up=rotate(q,roll_up)
    local ideal_up={x=-pointing.x*pointing.y,y=1-pointing.y*pointing.y,z=-pointing.z*pointing.y}
    local length=math.sqrt(dot(ideal_up,ideal_up))
    if length<0.1 then return wrist_roll end
    ideal_up={x=ideal_up.x/length,y=ideal_up.y/length,z=ideal_up.z/length}
    return math.deg(math.atan(dot(pointing,cross(ideal_up,actual_up)),dot(ideal_up,actual_up)))
end
-- Water projectiles can disappear between registry checks and reflected calls.
-- Failures must remain local to one visual, not disable the whole spray.
local water_skipped=0
local water_scan_errors=0
local function scan_water_visuals()
    local cls=uevr.api:find_uobject("Class /Script/Paper2D.PaperFlipbookComponent")
    if cls==nil then return end
    local pawn=uevr.api:get_local_pawn(0)
    if not valid(pawn) then return end
    local level=pawn:get_outer()
    if not valid(level) then return end
    local world=level:get_outer()
    if not valid(world) then return end
    local world_address=world:get_address()
    for _,obj in ipairs(UEVR_UObjectHook.get_objects_by_class(cls)) do
        pcall(function()
            if not valid(obj) or obj:get_short_name()~="PaperFlipbook" then return end
            local owner=obj:get_outer()
            if not valid(owner) or not owner:get_full_name():find("PersistentLevel.BP_HoseWater_C_",1,true) then return end
            local owner_level=owner:get_outer()
            if not valid(owner_level) then return end
            local owner_world=owner_level:get_outer()
            if not valid(owner_world) or owner_world:get_address()~=world_address then return end
            local id=obj:get_address()
            if water_visuals[id] then return end
            local r=obj:get_property("RelativeRotation")
            if not r then return end
            water_visuals[id]={obj=obj,owner=owner,
                saved={Pitch=r.Pitch,Yaw=r.Yaw,Roll=r.Roll},shadow=obj:get_property("CastShadow")}
            obj:call("SetCastShadow",false)
            inspect_water_axis(obj,owner)
            local entry=water_visuals[id]
            entry.retry_at=rig.clock+0.2
            local ok,err=pcall(function()
                if source_visible(entry) then make_round(entry) end
            end)
            if not ok then
                restore_round(entry)
                round_fallbacks=round_fallbacks+1
                round_last_error=tostring(err)
            end
        end)
    end
end
local function face_water_visual(e)
    if not valid(e.obj) or (e.owner and not valid(e.owner)) then return false end
    if e.rounded and not sync_curve(e) then return false end
    if not e.rounded and curve_live<CURVE_LIMIT and rig.clock>=(e.retry_at or 0)
        and source_visible(e) then
        e.retry_at=rig.clock+0.2
        local ok,err=pcall(make_round,e)
        if not ok then
            restore_round(e)
            round_last_error=tostring(err)
        end
    end
    local p=e.obj:call("K2_GetComponentLocation")
    if p==nil or type(p.X)~="number" or type(p.Y)~="number" or type(p.Z)~="number" then return false end
    local dx,dy,dz=rig.x-p.X,rig.y-p.Y,rig.z-p.Z
    local horizontal=math.sqrt(dx*dx+dy*dy)
    if horizontal*horizontal+dz*dz>1 then
        local yaw=horizontal>0.001 and math.deg(math.atan(dy,dx))+90 or 0
        local elevation=math.deg(math.atan(dz,horizontal))
        e.obj:call("K2_SetWorldRotation",{Pitch=0,Yaw=yaw,Roll=-elevation},false,{},true)
    end
    return true
end
local function update_water_visuals(dt)
    -- No permanent error latch. Retry discovery while other visuals continue.
    roll_failed=false
    roll_timer=roll_timer+(dt or 0)
    local interval=rig.clock<=rig.water_recent_until and 0.05 or 0.5
    if roll_timer>=interval then
        roll_timer=0
        local ok=pcall(scan_water_visuals)
        if not ok then water_scan_errors=water_scan_errors+1 end
    end
    for id,e in pairs(water_visuals) do
        local ok,active=pcall(face_water_visual,e)
        if not ok or not active then
            restore_round(e)
            water_visuals[id]=nil
            water_skipped=water_skipped+1
            -- Best-effort local cleanup only; never reset all active water.
            pcall(function()
                if valid(e.obj) then
                    e.obj:call("K2_SetRelativeRotation",e.saved,false,{},true)
                    e.obj:call("SetCastShadow",e.shadow)
                end
            end)
        end
    end
    water_report_timer=water_report_timer+(dt or 0)
    if water_report_timer>=1 then
        water_report_timer=0
        local count=0
        for _ in pairs(water_visuals) do count=count+1 end
        pcall(function() fs.write("firegirl_water_billboard_status.txt",
            "v34 growing curved animation; tracked visuals="..count..
            "; active curves="..curve_live.."/"..CURVE_LIMIT..
            "; curved segments created="..round_count..
            "; flat-spray fallbacks="..round_fallbacks..
            "; last curve error="..round_last_error..
            "; retired/unavailable visuals="..water_skipped..
            "; scan retries="..water_scan_errors..
            "; target eye="..string.format("%.1f,%.1f,%.1f",rig.x,rig.y,rig.z)..
            "; per-visual failures isolated; original collision/movement preserved") end)
    end
end

UEVR_UObjectHook.activate()
uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
    if failed then return end
    local ok,err=pcall(function()
        ready=false
        if not rig.first_person then
            if barrel.owner then clear_barrel() end
            hose_requested=false
            if nozzle then restore_nozzle() end
            if next(water_visuals) then restore_water_visuals() end
            return
        end
        local pawn=uevr.api:get_local_pawn(0)
        if not valid(pawn) or not pawn:get_full_name():find("BP_FireGirl_C",1,true) then
            clear_barrel()
            hose_requested=false
            return
        end
        -- The native AnalogHose input stores the actual water request here.
        -- Read only on the engine tick, never dereference game objects from XInput.
        local trigger=pawn:get_property("HoseTriggerValue")
        hose_requested=type(trigger)=="number" and trigger>0.05
        if hose_requested or pawn:get_property("HoseIsShooting")==true then
            if rig.clock>rig.water_recent_until then roll_timer=0.5 end
            rig.water_recent_until=rig.clock+1.0
        end
        if not rig.active then
            if barrel.owner then clear_barrel() end
            hose_requested=false
            restore_nozzle()
            restore_water_visuals()
            return
        end
        if not vr.is_runtime_ready() or not vr.is_using_controllers() then
            restore_nozzle()
            return
        end
        if position==nil then
            position=UEVR_Vector3f.new()
            rotation=UEVR_Quaternionf.new()
        end
        view_sign=rig.sign
        if seen_calibration~=rig.calibrations then
            seen_calibration=rig.calibrations
            calibrate=true
        end
        vr.get_pose(vr.get_right_controller_index(),position,rotation)
        local x,y,z,w=rotation.x,rotation.y,rotation.z,rotation.w
        local norm=x*x+y*y+z*z+w*w
        if norm<0.5 then return end
        local q=normalized(rotation)
        if calibrate then
            calibrate=false
            head_position=head_position or UEVR_Vector3f.new()
            head_rotation=head_rotation or UEVR_Quaternionf.new()
            vr.get_pose(vr.get_hmd_index(),head_position,head_rotation)
            local forward=rotate(normalized(head_rotation),{x=0,y=0,z=-1})
            local length=math.sqrt(forward.x*forward.x+forward.z*forward.z)
            if length<0.2 then
                baseline=nil
                log("Look level and click left stick again to calibrate.")
                return
            end
            forward={x=forward.x/length,y=0,z=forward.z/length}
            reference_forward=forward
            baseline=rotate({x=-q.x,y=-q.y,z=-q.z,w=q.w},forward)
            roll_up=rotate({x=-q.x,y=-q.y,z=-q.z,w=q.w},{x=0,y=1,z=0})
            log("Calibrated. Hand elevation now controls vertical aim.")
        end
        if baseline==nil then return end
        local pointing=rotate(q,baseline)
        wrist_roll=measure_roll(q,pointing)
        -- Let the last projectiles finish, then suspend water discovery and facing.
        if rig.clock<=rig.water_recent_until+1.0 and rig.water_recent_until>=0 then
            update_water_visuals(dt)
        elseif next(water_visuals) then
            restore_water_visuals()
            roll_timer=0.5
            pcall(function() fs.write("firegirl_water_billboard_status.txt",
                "V47 idle: released spray visuals; discovery and facing suspended.") end)
        end
        local vertical=math.max(-1,math.min(1,pointing.y))
        pitch=math.deg(math.asin(vertical))
        -- Supply a complete right-stick direction, rather than mixing hand Y
        -- with the physical stick X. Camera facing chooses the left/right sign.
        local aim_degrees=math.max(-MAX_TILT,math.min(MAX_TILT,pitch))
        if INVERT then aim_degrees=-aim_degrees end
        local radians=math.rad(aim_degrees)
        axis=math.floor(math.sin(radians)*32767)
        horizontal_axis=math.floor(math.cos(radians)*32767*view_sign)
        -- Keep the game's nozzle at its authored position while idle. Moving
        -- this arrow during ordinary walking can affect native aiming traces
        -- even when both virtual aim-stick axes have already been neutralized.
        if hose_requested and update_nozzle(pawn) then
            update_barrel(pawn,aim_degrees)
        else
            restore_nozzle()
        end
        ready=true
        elapsed=elapsed+(dt or 0)
        if elapsed>=1 then
            elapsed=0
            log("Running v13; forward/back walk; water faces camera; hand pitch="..string.format("%.1f",pitch)..
                "; wrist roll="..string.format("%.1f",wrist_roll)..
                "; hose request="..tostring(hose_requested)..
                "; trigger="..read(pawn,"HoseTriggerValue")..
                "; native shooting="..read(pawn,"HoseIsShooting")..
                "; shooting initiated="..read(pawn,"ShootingInitiated")..
                "; can shoot="..read(pawn,"CanShoot")..
                "; water billboard active="..tostring(not roll_failed)..
                "; right-stick X="..horizontal_axis.." Y="..axis..
                "; nozzle="..(desired and string.format("%.1f,%.1f,%.1f",desired.X,desired.Y,desired.Z) or "none")..
                "; ShootingAngle="..read(pawn,"ShootingAngle")..
                "; AimingAngle="..read(pawn,"AimingAngle")..
                "; TiltUp="..read(pawn,"TiltUp").."; TiltDown="..read(pawn,"TiltDown"))
        end
    end)
    if not ok then
        failed=true
        ready=false
        restore_nozzle()
        restore_water_visuals()
        log("STOPPED; input override disabled. Error: "..tostring(err))
    end
end)
uevr.sdk.callbacks.on_xinput_get_state(function(_,index,state)
    if index~=0 or failed or state==nil then return end
    if uevr.params.functions.is_drawing_ui() then return end
    -- Preserve the original left/right choice input while the native
    -- Yes/No portraits are visible. Gameplay remapping resumes afterward.
    if not rig.first_person or not rig.active or rig.choice then return end
    view_sign=rig.sign
    if rig.active then
        local forward=state.Gamepad.sThumbLY
        state.Gamepad.sThumbLX=math.max(-32767,math.min(32767,forward*view_sign))
        state.Gamepad.sThumbLY=0
    end
    if ready then
        if hose_requested then
            state.Gamepad.sThumbRX=horizontal_axis
            state.Gamepad.sThumbRY=axis
        else
            -- A resting or raised hand must not keep the game in aim mode.
            state.Gamepad.sThumbRX=0
            state.Gamepad.sThumbRY=0
        end
    end
end)
uevr.sdk.callbacks.on_pre_engine_tick(function()
    if rig.first_person and rig.active and not failed and ready then
        local ok,err=pcall(set_nozzle)
        if not ok then
            failed=true
            ready=false
            restore_nozzle()
            log("Nozzle update stopped: "..tostring(err))
        end
    end
end)
uevr.sdk.callbacks.on_script_reset(function()
    ready=false
    axis=0
    clear_barrel()
    restore_nozzle()
    restore_water_visuals()
    log("Reset; hand tracking removed and nozzle restored.")
end)
log("Loaded v13; hold LEFT stick click for 0.7 seconds and release to calibrate. Short click toggles side peek.")

end

do



-- Enemy visual copies: face primary monster artwork toward the player.
-- Original transforms, collision and child components remain under game control.
local targets,blocked,proxy_ids={},{},{}
local attempts={}
local recent_errors={}
local current_world=nil
local timer,report_timer=1,0
local last_report=nil
local failures=0
local candidate_count=0
local LIMIT=192
local function valid(o) return o~=nil and UEVR_UObjectHook.exists(o) end
local function report(s)
    if s==last_report then return end
    last_report=s
    print("[FGEnemy] "..s)
    pcall(function() fs.write("firegirl_enemy_status.txt",s) end)
end
local function count_targets()
    local n=0
    for _ in pairs(targets) do n=n+1 end
    return n
end
local function retiring(owner)
    return not valid(owner) or owner:get_full_name():find("DESTROYED_",1,true)~=nil
end
local function restore_one(id)
    local t=targets[id]
    if not t then return end
    if t.hid and not retiring(t.owner) and valid(t.source) then
        -- Restore only the flag we own. Keep the game's current bVisible
        -- value, including native hide-on-rescue/collection decisions.
        pcall(function() t.source:call("SetHiddenInGame",t.original_hidden,false) end)
    end
    if t.native_rotation and not retiring(t.owner) and valid(t.source) then
        pcall(function() t.source:call("K2_SetRelativeRotation",t.native_rotation,false,{},true) end)
    end
    if t.proxy_id then proxy_ids[t.proxy_id]=nil end
    if valid(t.proxy) then
        pcall(function() t.proxy:call("K2_DestroyComponent",t.proxy) end)
    end
    targets[id]=nil
end
local function restore_all()
    local ids={}
    for id in pairs(targets) do ids[#ids+1]=id end
    for _,id in ipairs(ids) do restore_one(id) end
end
local function location(obj) return obj:call("K2_GetComponentLocation") end
local function world_id(actor)
    if not valid(actor) then return nil end
    local level=actor:get_outer()
    if not valid(level) then return nil end
    local world=level:get_outer()
    if not valid(world) then return nil end
    return world:get_address()
end
local function facing_rotation(source,p)
    local dx,dy,dz=rig.x-p.X,rig.y-p.Y,rig.z-p.Z
    local length=math.sqrt(dx*dx+dy*dy+dz*dz)
    if length<1 then return nil end
    -- Local -Y faces the eye. Preserve the source's up direction projected
    -- into the new sprite plane, including upside-down/tilted mounts.
    local nx,ny,nz=dx/length,dy/length,dz/length
    local u=source:call("GetUpVector")
    local function project(x,y,z)
        local dot=x*nx+y*ny+z*nz
        x,y,z=x-dot*nx,y-dot*ny,z-dot*nz
        local n=math.sqrt(x*x+y*y+z*z)
        if n<0.001 then return nil end
        return {X=x/n,Y=y/n,Z=z/n}
    end
    local up=project(u.X,u.Y,u.Z) or project(0,0,1) or project(0,1,0)
    if not up then return nil end
    local yx,yy,yz=-nx,-ny,-nz
    local xx,xy,xz=yy*up.Z-yz*up.Y,yz*up.X-yx*up.Z,yx*up.Y-yy*up.X
    local horizontal=math.sqrt(xx*xx+xy*xy)
    if horizontal<0.001 then
        -- At the Euler singularity, use a tiny horizontal normal offset.
        return nil
    end
    return {Pitch=math.deg(math.atan(xz,horizontal)),
        Yaw=math.deg(math.atan(xy,xx)),Roll=math.deg(math.atan(-yz,up.Z))}
end
local function record_failure(id,source,name,err)
    local attempts_so_far=attempts[id] or 1
    blocked[id]={source=source,again=attempts_so_far<3 and rig.clock+attempts_so_far or math.huge}
    failures=failures+1
    recent_errors[#recent_errors+1]=name.." | attempt "..attempts_so_far.." | "..tostring(err)
    if #recent_errors>16 then table.remove(recent_errors,1) end
    pcall(function() fs.write("firegirl_enemy_error.txt",table.concat(recent_errors,"\n")) end)
end
local function fail_one(id,err)
    local t=targets[id]
    local name=t and t.name or tostring(id)
    record_failure(id,t and t.source,name,err)
    restore_one(id)
end
local impact_name="Flipbook_water_impact_splash"
local impacts,impact_classes={},{}
local hidden_count,next_lookup=0,0
local next_idle_impact_scan=0
local function new_sample()
    return {frames=0,seconds=0,impact_scans=0}
end
local idle_sample,water_sample=new_sample(),new_sample()
local function report_sample(s)
    if s.frames==0 then return "no samples" end
    return string.format("%.1f ms mean over %d frames, %d impact scans",1000*s.seconds/s.frames,s.frames,s.impact_scans)
end
local function hide_impact(obj)
    local art=obj:get_property("SourceFlipbook")
    if not valid(art) or art:get_short_name()~=impact_name then return end
    local id=obj:get_address()
    if not obj:get_property("bHiddenInGame") then
        obj:call("SetHiddenInGame",true,false)
        if impacts[id]~=obj then hidden_count=hidden_count+1 end
        impacts[id]=obj
    end
end
local function release_impacts(all)
    for id,obj in pairs(impacts) do
        if not valid(obj) then impacts[id]=nil
        else
            local art=obj:get_property("SourceFlipbook")
            if all or not valid(art) or art:get_short_name()~=impact_name then
                obj:call("SetHiddenInGame",false,false)
                impacts[id]=nil
            end
        end
    end
end
local flip_class
local function scan_impacts()
    release_impacts(false)
    if rig.clock>=next_lookup then
        next_lookup=rig.clock+1
        flip_class=uevr.api:find_uobject("Class /Script/Paper2D.PaperFlipbookComponent")
        for _,name in ipairs({"BP_WaterImpactSplash","BP_ReducedWaterImpactSplash1","BP_WaterSplash"}) do
            if not valid(impact_classes[name]) then
                local path="/Game/GameLogic/Blueprints/PlayerProjectiles/"..name.."."..name.."_C"
                impact_classes[name]=uevr.api:find_uobject("BlueprintGeneratedClass "..path)
            end
        end
    end
    if not valid(flip_class) then return end
    for _,cls in pairs(impact_classes) do
        if valid(cls) then
            for _,actor in ipairs(UEVR_UObjectHook.get_objects_by_class(cls)) do
                if valid(actor) and world_id(actor)==current_world then
                    local obj=actor:call("GetComponentByClass",flip_class)
                    if valid(obj) then hide_impact(obj) end
                end
            end
        end
    end
end
local marker_art
local function create_copy(source,owner,cls,static)
    local id=source:get_address()
    attempts[id]=(attempts[id] or 0)+1
    local art=source:get_property(static and "SourceSprite" or "SourceFlipbook")
    local art_path=valid(art) and art:get_full_name():lower() or ""
    local character=not static and (art_path:find("/survivors/",1,true)
        or art_path:find("/firehouse/",1,true) or art_path:find("/streets/",1,true)
        or art_path:find("/story/characters/",1,true))
    if character and valid(source:get_property("AttachParent"))
        and source~=owner:get_property("RootComponent")
        and source:call("GetCollisionEnabled")==0 and source:call("GetNumChildrenComponents")==0 then
        local r=source:get_property("RelativeRotation")
        targets[id]={source=source,owner=owner,name=source:get_full_name(),
            native_rotation={Pitch=r.Pitch,Yaw=r.Yaw,Roll=r.Roll}}
        return
    end
    local host=owner
    if attempts[id]>1 then
        local pawn=uevr.api:get_local_pawn(0)
        if valid(pawn) and world_id(pawn)==current_world then host=pawn end
    end
    local copy=uevr.api:add_component_by_class(host,cls,false)
    if copy==nil then error("Could not create enemy visual copy") end
    -- Register before setup, so partial failures can destroy the copy safely.
    targets[id]={source=source,owner=owner,proxy=copy,
        original_hidden=source:get_property("bHiddenInGame"),
        name=source:get_full_name(),proxy_id=copy:get_address(),created=rig.clock,flipbook_address=nil,static=static==true}
    proxy_ids[copy:get_address()]=true
    copy:call("SetCollisionEnabled",0)
    copy:call("SetVisibility",false,false)
    copy:call("SetHiddenInGame",false,false)
    local attached=copy:call("K2_AttachToComponent",source,"",0,0,0,false)
    if attached==false then error("Could not attach enemy visual copy") end
    copy:set_property("RelativeLocation",{X=0,Y=0,Z=0})
    local art=source:get_property(static and "SourceSprite" or "SourceFlipbook")
    local marker=valid(art) and marker_art(art:get_full_name())
    targets[id].marker=marker
    -- Flip only marker artwork, preserving native anchors and door logic.
    copy:set_property("RelativeScale3D",{X=marker and -1 or 1,Y=1,Z=1})
    if not static then
        copy:call("SetLooping",false)
        if copy:get_class():find_function("Stop") then copy:call("Stop") end
    end
end
marker_art=function(art_path)
    local art=art_path:lower()
    return art:find("/sprites/ui_sprites/roomarrows/",1,true)~=nil
        or art:find("/sprites/ui_sprites/umg/exit/",1,true)~=nil
        or art:find("/3dmodels/rooms/exit_sign_",1,true)~=nil
end
local function eligible_visual(owner_path,cname,art_path)
    local path,art=owner_path:lower(),art_path:lower()
    if art:find("/arm/",1,true) or art:find("/projectiles/",1,true)
        or art:find("/portraits/",1,true) then return false end
    local monster=art:find("/sprites/monsters/",1,true)
    local trap=path:find("/blueprints/fireandtraps/",1,true)
        and art:find("/sprites/fire/",1,true)
    local enemy=cname:sub(1,3)=="BP_" and (monster or trap)
    local survivor=art:find("/sprites/survivors/",1,true) and cname:sub(1,3)=="BP_"
    local staff=path:find("/blueprints/firehouse/characters/",1,true)
        and (art:find("/sprites/firehouse/",1,true) or art:find("/sprites/story/characters/",1,true))
    local recruit=path:find("/blueprints/firehouse/upgrades/recruit/",1,true)
        and art:find("/sprites/firehouse/",1,true)
    local background=path:find("/blueprints/backgroundstuff/firehousebgdudes/",1,true)
        and (art:find("/sprites/firehouse/",1,true) or art:find("/sprites/streets/",1,true))
    -- Includes native pickup word animations as well as the collectible art.
    -- Recruit price tags and dialogue/choice portraits are separate classes.
    local pickup=path:find("/blueprints/pickups/",1,true)
        and art:find("/sprites/",1,true)
    return not not (enemy or survivor or staff or recruit or background or pickup or marker_art(art))
end

local function scan()
    local cls=uevr.api:find_uobject("Class /Script/Paper2D.PaperFlipbookComponent")
    if not cls then return end
    local pending={}
    candidate_count=0
    for id,entry in pairs(blocked) do
        if not valid(entry.source) then blocked[id]=nil;attempts[id]=nil
        elseif rig.clock>=entry.again then blocked[id]=nil end
    end
    for _,obj in ipairs(UEVR_UObjectHook.get_objects_by_class(cls)) do
        -- Copy only primary Blueprint enemy bodies, never generated copies,
        -- background PaperFlipbookActors, arm pieces, fire or projectiles.
        if valid(obj) and not proxy_ids[obj:get_address()]
            and obj:get_full_name():find("PersistentLevel",1,true) then
            local owner=obj:get_outer()
            local art=obj:get_property("SourceFlipbook")
            if not retiring(owner) and valid(art) and world_id(owner)==current_world then
                if art:get_short_name()==impact_name then hide_impact(obj) end
                local cname=owner:get_class():get_short_name()
                local low=art:get_full_name():lower()
                local owner_path=owner:get_class():get_full_name():lower()
                if eligible_visual(owner_path,cname,low) then
                    local id=obj:get_address()
                    local tracked=targets[id]~=nil
                    local shown=obj:get_property("bVisible")
                    if shown and (tracked or not obj:get_property("bHiddenInGame"))
                        and not owner:get_property("bHidden") then
                        candidate_count=candidate_count+1
                        if not targets[id] and not blocked[id] then
                            local p=location(obj)
                            pending[#pending+1]={source=obj,owner=owner,id=id,
                                distance=(p.X-rig.x)^2+(p.Y-rig.y)^2+(p.Z-rig.z)^2}
                        end
                    end
                end
            end
        end
    end
    -- Static exit direction signs use PaperSprite, not a flipbook. Copy only
    -- the verified marker art, sharing the existing proxy lifecycle/limits.
    local sprite_cls=uevr.api:find_uobject("Class /Script/Paper2D.PaperSpriteComponent")
    if sprite_cls then
        for _,obj in ipairs(UEVR_UObjectHook.get_objects_by_class(sprite_cls)) do
            pcall(function()
                if not valid(obj) or proxy_ids[obj:get_address()]
                    or not obj:get_full_name():find("PersistentLevel",1,true) then return end
                local owner=obj:get_outer()
                local art=obj:get_property("SourceSprite")
                if retiring(owner) or not valid(art) or world_id(owner)~=current_world
                    or not marker_art(art:get_full_name()) then return end
                local id=obj:get_address()
                if obj:get_property("bVisible") and not owner:get_property("bHidden")
                    and (targets[id] or not obj:get_property("bHiddenInGame")) then
                    candidate_count=candidate_count+1
                    if not targets[id] and not blocked[id] then
                        local p=location(obj)
                        pending[#pending+1]={source=obj,owner=owner,id=id,
                            cls=sprite_cls,static=true,
                            distance=(p.X-rig.x)^2+(p.Y-rig.y)^2+(p.Z-rig.z)^2}
                    end
                end
            end)
        end
    end
    -- Nearby enemies first; avoid creating many components in a single frame.
    table.sort(pending,function(a,b) return a.distance<b.distance end)
    for id,t in pairs(targets) do
        if valid(t.source) and not retiring(t.owner) then
            local p=location(t.source)
            if (p.X-rig.x)^2+(p.Y-rig.y)^2+(p.Z-rig.z)^2>3000^2 then
                restore_one(id)
                attempts[id]=nil
            end
        end
    end
    local active=count_targets()
    for i=1,math.min(8,#pending) do
        if active>=LIMIT or pending[i].distance>2400^2 then break end
        local item=pending[i]
        local ok,err=pcall(create_copy,item.source,item.owner,item.cls or cls,item.static)
        if not ok then
            if not targets[item.id] then
                record_failure(item.id,item.source,item.source:get_full_name(),err)
            else fail_one(item.id,err) end
        else active=active+1 end
    end
end
local function sync(id,t)
    if retiring(t.owner) or not valid(t.source)
        or world_id(t.owner)~=current_world then restore_one(id);return end
    if t.native_rotation then
        local p=location(t.source)
        local dx,dy=rig.x-p.X,rig.y-p.Y
        if dx*dx+dy*dy>1 then
            local r=t.source:call("K2_GetComponentRotation")
            t.source:call("K2_SetWorldRotation",{Pitch=r.Pitch,Yaw=math.deg(math.atan(dy,dx))+90,Roll=r.Roll},false,{},true)
        end
        return
    end
    if not valid(t.proxy) then
        if t.hid then
            t.source:call("SetHiddenInGame",t.original_hidden,false)
            t.hid=false
        end
        if rig.clock-t.created>1 then error("Copy untracked; original artwork retained") end
        return
    end
    local art=t.source:get_property(t.static and "SourceSprite" or "SourceFlipbook")
    if not valid(art) then
        t.proxy:call("SetVisibility",false,false)
        if t.hid then
            t.source:call("SetHiddenInGame",t.original_hidden,false)
            t.hid=false
        end
        return
    end
    local art_id=art:get_address()
    if art_id~=t.flipbook_address then
        t.proxy:call(t.static and "SetSprite" or "SetFlipbook",art)
        local assigned=t.proxy:get_property(t.static and "SourceSprite" or "SourceFlipbook")
        if not valid(assigned) or assigned:get_address()~=art_id then error("Artwork assignment failed") end
        t.proxy:call("SetCollisionEnabled",0)
        t.flipbook_address=art_id
    end
    if not t.static then
        local time=t.source:call("GetPlaybackPosition")
        if type(time)=="number" then t.proxy:call("SetPlaybackPosition",time,false) end
    end
    if t.source:get_class():find_function("GetSpriteColor")
        and t.proxy:get_class():find_function("SetSpriteColor") then
        pcall(function() t.proxy:call("SetSpriteColor",t.source:call("GetSpriteColor")) end)
    end
    local p=location(t.source)
    if t.marker then
        -- Fixed world-side offset: the marker stays beside the doorway when
        -- turning or walking past it instead of orbiting around the eye.
        p={X=p.X,Y=p.Y-80,Z=p.Z}
    end
    local rotation=facing_rotation(t.source,p)
    if rotation then
        t.proxy:call("K2_SetWorldRotation",rotation,false,{},true)
        t.has_pose=true
    elseif not t.has_pose then return end
    -- Keep the original sprite pivot anchored at its actual world position.
    t.proxy:call("K2_SetWorldLocation",p,false,{},true)
    -- bVisible remains game-controlled. Use a separate hidden-render flag
    -- to suppress original artwork, so native SetVisibility(true) does not
    -- reveal it alongside the copy. Propagation MUST remain false because
    -- the collision-free copy is attached beneath the original component.
    local hidden=not t.source:get_property("bVisible") or t.owner:get_property("bHidden")
    t.proxy:call("SetHiddenInGame",hidden,false)
    t.proxy:call("SetVisibility",not hidden,false)
    t.source:call("SetHiddenInGame",true,false)
    t.hid=true
end
uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
    if not rig.active then
        release_impacts(true)
        restore_all()
        blocked={}
        attempts={}
        timer=1
        report("v17 suspended in menus/non-gameplay; original enemy artwork restored.")
        return
    end
    local ok_world,w=pcall(function() return world_id(uevr.api:get_local_pawn(0)) end)
    if not ok_world or not w then return end
    if current_world~=w then
        release_impacts(true)
        restore_all()
        blocked={}
        attempts={}
        proxy_ids={}
        current_world=w
        timer=1
    end
    local recent=rig.clock<=rig.water_recent_until
    local sample=recent and water_sample or idle_sample
    if recent or rig.clock>=next_idle_impact_scan then
        next_idle_impact_scan=rig.clock+0.5
        sample.impact_scans=sample.impact_scans+1
        local ok_splash,splash_err=pcall(scan_impacts)
        if not ok_splash and report_timer>=1.95 then pcall(function() fs.write("firegirl_impact_error.txt",tostring(splash_err)) end) end
    end
    if dt and dt>0 then
        sample.frames=sample.frames+1
        sample.seconds=sample.seconds+dt
        if idle_sample.seconds+water_sample.seconds>=10 then
            pcall(function() fs.write("firegirl_v47_performance.txt",
                "Idle: "..report_sample(idle_sample).."\nHose active or recently used: "..report_sample(water_sample)) end)
            idle_sample,water_sample=new_sample(),new_sample()
        end
    end
    timer=timer+(dt or 0)
    report_timer=report_timer+(dt or 0)
    -- Isolate failures so one enemy cannot disable the other visual copies.
    local ids={}
    for id in pairs(targets) do ids[#ids+1]=id end
    for _,id in ipairs(ids) do
        local t=targets[id]
        if t then
            local ok,err=pcall(sync,id,t)
            if not ok then fail_one(id,err) end
        end
    end
    if timer>=0.5 then
        timer=0
        local ok,err=pcall(scan)
        if not ok then
            report("v17 scan error: "..tostring(err))
            pcall(function() fs.write("firegirl_enemy_error.txt",tostring(err)) end)
        end
    end
    if report_timer>=2 then
        report_timer=0
        local classes={}
        for _,t in pairs(targets) do
            if valid(t.owner) then
                local name=t.owner:get_class():get_short_name()
                classes[name]=(classes[name] or 0)+1
            end
        end
        local entries={}
        for name,n in pairs(classes) do entries[#entries+1]=name.."="..n end
        table.sort(entries)
        local anchors={}
        local sampled=0
        for _,t in pairs(targets) do
            if sampled>=8 then break end
            pcall(function()
                if not valid(t.source) or not valid(t.proxy) then return end
                local s=location(t.source)
                local p=location(t.proxy)
                anchors[#anchors+1]=t.name.."; sourceZ="..string.format("%.2f",s.Z)..
                    "; copyZ="..string.format("%.2f",p.Z)..
                    "; sourceVisible="..tostring(t.source:get_property("bVisible"))..
                    "; sourceHidden="..tostring(t.source:get_property("bHiddenInGame"))..
                    "; copyVisible="..tostring(t.proxy:get_property("bVisible"))..
                    "; copyHidden="..tostring(t.proxy:get_property("bHiddenInGame"))
                sampled=sampled+1
            end)
        end
        pcall(function() fs.write("firegirl_enemy_anchor_status.txt",table.concat(anchors,"\n")) end)
        report("V42 flat impact sprites hidden="..hidden_count.."; artwork copies="..count_targets().."/"..LIMIT..
            "; visible character/item/marker candidates="..candidate_count..
            "; failures="..failures.."\n"..table.concat(entries,", ")..
            "\nOriginal hitboxes preserved; visual copies have no collision.")
    end
end)
uevr.sdk.callbacks.on_script_reset(function()
    release_impacts(true)
    restore_all()
    blocked={}
        attempts={}
    report("Reset; all enemy visual copies removed and original artwork restored.")
end)
report("Loaded v25; native original-art suppression; game visibility controls copies; interactions/collision preserved.")

end

do
-- Reposition the game's existing Yes/No choice heads, retaining native
-- animation, visibility, selection feedback and action bindings.
local entries={}
local tracked_pawn=nil
local report_timer=0
local last_report=nil
local DISTANCE=75
local HALF_GAP=21
local HEIGHT=15
local SIZE=0.35
local function valid(o)
    if o==nil then return false end
    local ok,exists=pcall(function() return UEVR_UObjectHook.exists(o) end)
    return ok and exists
end
local function vec(v) return {X=v.X,Y=v.Y,Z=v.Z} end
local function same(a,b)
    return b and math.abs(a.X-b.X)<0.0001 and math.abs(a.Y-b.Y)<0.0001 and math.abs(a.Z-b.Z)<0.0001
end
local function restore_one(name)
    local e=entries[name]
    if not e then return end
    if valid(e.label) then pcall(function() e.label:call("K2_DestroyComponent",e.label) end) end
    pcall(function()
        if not valid(e.obj) then return end
        e.obj:call("K2_SetRelativeLocation",e.location,false,{},true)
        e.obj:call("K2_SetRelativeRotation",e.rotation,false,{},true)
        e.obj:set_property("RelativeScale3D",e.native_scale)
        e.obj:call("SetCastShadow",e.shadow)
    end)
    entries[name]=nil
end
local function restore_all()
    restore_one("Yes")
    restore_one("No")
    rig.choice=false
end
local function create_choice_label(pawn,obj,e,name)
    local cls=uevr.api:find_uobject("Class /Script/Engine.TextRenderComponent")
    if cls==nil then error("TextRenderComponent class unavailable") end
    local text=uevr.api:add_component_by_class(pawn,cls,false)
    if not text then error("Could not create choice text") end
    e.label=text
    e.label_frames=0
    text:set_property("bVisible",false)
    text:set_property("bHiddenInGame",false)
    text:call("SetCollisionEnabled",0)
    text:call("SetCastShadow",false)
    -- Verified live UE4.27 method: SetText takes FString, not FText.
    text:call("SetText",name:upper())
    text:call("SetWorldSize",14)
    text:call("SetHorizontalAlignment",1)
    text:call("SetVerticalAlignment",1)
    text:call("SetTextRenderColor",{R=255,G=255,B=255,A=255})
    local attached=text:call("K2_AttachToComponent",obj,"",0,0,0,false)
    if attached==false then error("Could not attach choice text") end
    -- The existing frame panels sit at Z=-20.98 and Y=-1 under each head.
    -- TextRender faces local +X, Paper2D faces -Y: rotate the text -90 yaw.
    text:set_property("RelativeLocation",{X=0,Y=-2,Z=-20.98})
    text:set_property("RelativeRotation",{Pitch=0,Yaw=-90,Roll=0})
    text:set_property("RelativeScale3D",{X=1,Y=1,Z=1})
end
local function move_choice(pawn,name,side,yaw)
    local obj=pawn:get_property(name)
    if not valid(obj) then restore_one(name);return false end
    if not obj:get_property("bVisible") or obj:get_property("bHiddenInGame")
        or pawn:get_property("bHidden") then
        restore_one(name)
        return false
    end
    local e=entries[name]
    if e and (not valid(e.obj) or e.obj:get_address()~=obj:get_address()) then
        restore_one(name)
        e=nil
    end
    if not e then
        local p=obj:get_property("RelativeLocation")
        local r=obj:get_property("RelativeRotation")
        local s=obj:get_property("RelativeScale3D")
        e={obj=obj,location=vec(p),rotation={Pitch=r.Pitch,Yaw=r.Yaw,Roll=r.Roll},
            native_scale=vec(s),shadow=obj:get_property("CastShadow")}
        entries[name]=e
        obj:call("SetCastShadow",false)
    end
    -- Preserve native size changes used for selection emphasis; avoid
    -- multiplying our own scale again on subsequent ticks.
    local current=vec(obj:get_property("RelativeScale3D"))
    if not same(current,e.applied_scale) then e.native_scale=current end
    local scale={X=e.native_scale.X*SIZE,Y=e.native_scale.Y*SIZE,Z=e.native_scale.Z*SIZE}
    obj:set_property("RelativeScale3D",scale)
    e.applied_scale=scale
    local forward_x,forward_y=math.cos(yaw),math.sin(yaw)
    local right_x,right_y=-forward_y,forward_x
    local p={X=rig.x+DISTANCE*forward_x+side*HALF_GAP*right_x,
        Y=rig.y+DISTANCE*forward_y+side*HALF_GAP*right_y,Z=rig.z+HEIGHT}
    obj:call("K2_SetWorldRotation",{Pitch=0,Yaw=math.deg(yaw)-90,Roll=0},false,{},true)
    obj:call("K2_SetWorldLocation",p,false,{},true)
    if not e.label then create_choice_label(pawn,obj,e,name) end
    e.label_frames=e.label_frames+1
    if e.label_frames>5 and not valid(e.label) then error("Choice text disappeared") end
    e.label:set_property("bVisible",true)
    return true
end
local function report(s)
    if s==last_report then return end
    last_report=s
    print("[FGChoices] "..s)
    pcall(function() fs.write("firegirl_choice_status.txt",s) end)
end
uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
    if not rig.active or rig.menu then restore_all();return end
    local ok,err=pcall(function()
        local pawn=uevr.api:get_local_pawn(0)
        if not valid(pawn) then restore_all();return end
        local id=pawn:get_address()
        if tracked_pawn~=id then restore_all();tracked_pawn=id end
        local yaw=math.rad(rig.peek and -90 or (rig.sign==1 and 0 or 180))
        local yes,no=false,false
        local yok,yerr=pcall(function() yes=move_choice(pawn,"Yes",-1,yaw) end)
        if not yok then restore_one("Yes");report("Yes portrait retry: "..tostring(yerr)) end
        local nok,nerr=pcall(function() no=move_choice(pawn,"No",1,yaw) end)
        if not nok then restore_one("No");report("No portrait retry: "..tostring(nerr)) end
        rig.choice=yes or no
        report_timer=report_timer+(dt or 0)
        if report_timer>=0.5 then
            report_timer=0
            report("v20 Yes="..tostring(yes).."; No="..tostring(no)..
                "; native choice-stick input="..tostring(rig.choice)..
                "; original animation/visibility preserved")
        end
    end)
    if not ok then restore_all();report("Choice layout retry: "..tostring(err)) end
end)
uevr.sdk.callbacks.on_script_reset(function()
    restore_all()
    report("Reset; original Yes/No transforms restored.")
end)
report("Loaded v20; waiting for native Yes/No choice heads.")

end


do
-- Mirror nearby scenery across the gameplay lane (world Y). A 180-degree
-- player turn changes the viewing direction, not the room geometry.
local copies,generated={},{}
local world_id,plane_y
local timer=1
local BENCHMARK=false
local LIMIT=1
local phase,elapsed,details,shown_shell,shown_props=1,0,false,0,0
local samples,results={},{}
local origin_x,origin_y,origin_z
local counts_min,counts_max=99,0
local report_file="firegirl_scenery_performance.txt"
local function restart()
    if not BENCHMARK or phase>4 then return end
    phase,elapsed,details,shown_shell,shown_props=1,0,false,0,0
    samples,results={},{}
    counts_min,counts_max=99,0
    origin_x=nil
end
local function sample(dt)
    if not BENCHMARK or phase>4 or shown_shell~=1 or not dt or dt<=0 then return end
    if origin_x and (math.abs(rig.x-origin_x)>30 or math.abs(rig.y-origin_y)>30 or math.abs(rig.z-origin_z)>30) then
        restart();timer=1;return
    end
    if not origin_x then origin_x,origin_y,origin_z=rig.x,rig.y,rig.z end
    elapsed=elapsed+dt
    if elapsed<=3 then return end
    samples[#samples+1]=dt*1000
    counts_min=math.min(counts_min,shown_props)
    counts_max=math.max(counts_max,shown_props)
    if elapsed<10 then return end
    table.sort(samples)
    local sum=0
    for _,ms in ipairs(samples) do sum=sum+ms end
    results[#results+1]=string.format("%s | wall=1 | extra props=%d-%d | frames=%d | mean=%.2f ms | p95=%.2f ms",
        details and "Walls + props" or "Walls only",counts_min,counts_max,#samples,sum/#samples,samples[math.ceil(#samples*0.95)])
    phase=phase+1
    details=phase==2 or phase==3
    elapsed,samples,counts_min,counts_max,timer=0,{},99,0,1
    fs.write(report_file,(phase>4 and "Complete" or "In progress").." - engine tick intervals\n"..table.concat(results,"\n"))
end
if BENCHMARK then fs.write(report_file,"Waiting for a mirrored firehouse wall.") end
local function valid(o) return o and UEVR_UObjectHook.exists(o) end
local function remove(id)
    local c=copies[id]
    copies[id]=nil
    generated[c.address]=nil
    pcall(function()
        if valid(c.obj) then c.obj:call("K2_DestroyComponent",c.obj) end
    end)
end
local function clear()
    for id in pairs(copies) do remove(id) end
    restart()
    world_id,plane_y=nil,nil
    timer=1
end
local last_scan_x,last_scan_z,last_scan_time
local function is_scenery(mesh)
    local name=mesh:get_full_name()
    if name=="StaticMesh /Game/Assets/3DModels/FireHouse/firehouse.firehouse" then return "wall" end
    if details and (name:match("/Garage/toolchest%.toolchest$") or name:match("/Garbage/garbage_can_withlid%.garbage_can_withlid$")
        or name:match("/FireHouse/desk_reception%.desk_reception$") or name:match("/Store/mannequin_[ab]%.mannequin_[ab]$")) then return "prop" end
end
local function candidate(source)
    if not valid(source) or generated[source:get_address()] then return end
    if source:get_class():get_short_name()~="StaticMeshComponent" then return end
    local owner=source:get_outer()
    if not valid(owner) or owner:get_property("bHidden") then return end
    local level=owner:get_outer()
    if not valid(level) then return end
    local world=level:get_outer()
    if not valid(world) or world:get_address()~=world_id then return end
    if not source:get_property("bVisible") or source:get_property("bHiddenInGame") then return end
    local mesh=source:get_property("StaticMesh")
    local kind=valid(mesh) and is_scenery(mesh)
    if not kind then return end
    local p=source:call("K2_GetComponentLocation")
    local s=source:call("K2_GetComponentScale")
    local bounds=mesh:call("GetBounds")
    local origin,extent=bounds.Origin,bounds.BoxExtent
    local center={X=p.X,Y=p.Y,Z=p.Z}
    local radius={X=0,Y=0,Z=0}
    for axis,method in pairs({X="GetForwardVector",Y="GetRightVector",Z="GetUpVector"}) do
        local dir=source:call(method)
        for _,k in ipairs({"X","Y","Z"}) do
            center[k]=center[k]+dir[k]*s[axis]*origin[axis]
            radius[k]=radius[k]+math.abs(dir[k]*s[axis])*extent[axis]
        end
    end
    -- Keep the whole reflected mesh outside the player's lane. Bounds
    -- include off-center pivots, rotation and nonuniform world scale.
    local gap=math.max(0,math.abs(plane_y-center.Y)-radius.Y)
    local dx=math.max(0,math.abs(center.X-rig.x)-radius.X)
    local dz=math.max(0,math.abs(center.Z-rig.z)-radius.Z)
    if dx>1800 or dz>550 then return end
    return {kind=kind,id=source:get_address(),source=source,owner=owner,mesh=mesh,
        pos=p,scale=s,dist=dx*dx+dz*dz+gap*gap}
end
local function display(t,cls)
    local c=copies[t.id]
    if c and not valid(c.obj) then remove(t.id);c=nil end
    if not c then
        local obj=uevr.api:add_component_by_class(t.owner,cls,false)
        assert(obj,"could not create scenery copy")
        c={obj=obj,address=obj:get_address()}
        copies[t.id]=c
        generated[c.address]=true
        obj:call("SetVisibility",false,false)
        obj:call("SetCollisionEnabled",0)
        obj:call("SetGenerateOverlapEvents",false)
        obj:call("SetCastShadow",false)
        obj:call("SetStaticMesh",t.mesh)
        local assigned=obj:get_property("StaticMesh")
        assert(valid(assigned) and assigned:get_address()==t.mesh:get_address(),"building mesh assignment failed")
        for slot=0,t.source:call("GetNumMaterials")-1 do
            local mat=t.source:call("GetMaterial",slot)
            if valid(mat) then obj:call("SetMaterial",slot,mat) end
        end
    end
    local rotation=t.source:call("K2_GetComponentRotation")
    local s,p=t.scale,t.pos
    c.obj:call("SetWorldScale3D",{X=s.X,Y=-s.Y,Z=s.Z})
    c.obj:call("K2_SetWorldRotation",{Pitch=rotation.Pitch,Yaw=-rotation.Yaw,Roll=-rotation.Roll},false,{},true)
    c.obj:call("K2_SetWorldLocation",{X=p.X,Y=2*plane_y-p.Y+2,Z=p.Z-1},false,{},true)
    c.obj:call("SetVisibility",true,false)
end
local function scan()
    local cls=uevr.api:find_uobject("Class /Script/Engine.StaticMeshComponent")
    if not cls then return end
    local near,keep={},{}
    local errors,reason=0,"none"
    for _,obj in ipairs(UEVR_UObjectHook.get_objects_by_class(cls)) do
        local ok,t=pcall(candidate,obj)
        if ok and t then near[#near+1]=t
        elseif not ok then errors=errors+1;reason=tostring(t) end
    end
    table.sort(near,function(a,b) return a.dist<b.dist or (a.dist==b.dist and a.id<b.id) end)
    local selected={}
    local wall,props=0,0
    for _,t in ipairs(near) do
        if t.kind=="wall" and wall<LIMIT or t.kind=="prop" and props<6 then
            if t.kind=="wall" then wall=wall+1 else props=props+1 end
            selected[#selected+1]=t
            keep[t.id]=true
        end
    end
    shown_props,shown_shell=0,0
    for id in pairs(copies) do if not keep[id] then remove(id) end end
    local added,shown=0,0
    for _,t in ipairs(selected) do
        if copies[t.id] or added<5 then
            if not copies[t.id] then added=added+1 end
            local ok,err=pcall(display,t,cls)
            if ok then shown=shown+1
                if t.kind=="wall" then shown_shell=shown_shell+1 else shown_props=shown_props+1 end
            else
                if copies[t.id] then remove(t.id) end
                errors=errors+1;reason=tostring(err)
            end
        end
    end
    fs.write("firegirl_scenery_status.txt",string.format("Candidates %d, mirrored %d, errors %d. Last error %s",#near,shown,errors,reason))
end
uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
    if not rig.active or not rig.first_person then
        if world_id then clear() end
        return
    end
    timer=timer+(dt or 0)
    sample(dt)
    if timer<0.9 then return end
    timer=0
    local ok,err=pcall(function()
        local pawn=uevr.api:get_local_pawn(0)
        if not valid(pawn) then clear();return end
        local id=pawn:get_outer():get_outer():get_address()
        if world_id~=id or math.abs(rig.y-plane_y)>1 then
            clear()
            world_id,plane_y=id,rig.y
            timer=0
        end
        local source_id,c=next(copies)
        if source_id and last_scan_time and rig.clock-last_scan_time<8
            and math.abs(rig.x-last_scan_x)<25 and math.abs(rig.z-last_scan_z)<25
            and valid(c.obj) then return end
        scan()
        last_scan_x,last_scan_z,last_scan_time=rig.x,rig.z,rig.clock
    end)
    if not ok then
        clear()
        timer=0
        pcall(function() fs.write("firegirl_scenery_status.txt",tostring(err)) end)
    end
end)
uevr.sdk.callbacks.on_script_reset(clear)
end

do
-- The side-scrolling lane runs along world X. Extend the native axe box
-- along that lane so the same adjustment works when the player turns.
local reach=30
local state
local check_at=0
local function valid(o) return o~=nil and UEVR_UObjectHook.exists(o) end
local function matches(a,b)
    return math.abs(a.X-b.X)<0.01 and math.abs(a.Y-b.Y)<0.01 and math.abs(a.Z-b.Z)<0.01
end
local function release()
    if state and valid(state.box) then
        local current=state.box:get_property("BoxExtent")
        if matches(current,state.applied) then state.box:call("SetBoxExtent",state.original,false) end
    end
    state=nil
end
local function update()
    if not rig.active or not rig.first_person then
        if state then release() end
        check_at=0
        return
    end
    if rig.clock<check_at then return end
    check_at=rig.clock+0.15
    local pawn=uevr.api:get_local_pawn(0)
    local box=valid(pawn) and pawn:get_property("AxeCollision") or nil
    if state and (not valid(box) or not valid(state.box) or box:get_address()~=state.id) then release() end
    if not valid(box) then return end
    local current=box:get_property("BoxExtent")
    if state and matches(current,state.applied) then return end
    local axis,alignment="X",0
    for key,method in pairs({X="GetForwardVector",Y="GetRightVector",Z="GetUpVector"}) do
        local score=math.abs(box:call(method).X)
        if score>alignment then axis,alignment=key,score end
    end
    local scale=math.abs(box:call("K2_GetComponentScale")[axis])
    if scale<0.001 or alignment<0.9 then return end
    local base={X=current.X,Y=current.Y,Z=current.Z}
    -- Respect gameplay resizing another axis without accumulating our bonus.
    if state and math.abs(base[state.axis]-state.applied[state.axis])<0.01 then
        base[state.axis]=state.original[state.axis]
    end
    local applied={X=base.X,Y=base.Y,Z=base.Z}
    applied[axis]=base[axis]+reach/scale
    box:call("SetBoxExtent",applied,false)
    state={box=box,id=box:get_address(),original=base,applied=applied,axis=axis}
    local result=box:get_property("BoxExtent")
    fs.write("firegirl_axe_reach_status.txt",string.format("Axis %s, native half-extent %.1f, readback %.1f, world scale %.2f",axis,base[axis],result[axis],scale))
end
local last_error
uevr.sdk.callbacks.on_post_engine_tick(function()
    local ok,err=pcall(update)
    if not ok and tostring(err)~=last_error then
        last_error=tostring(err)
        pcall(function() fs.write("firegirl_axe_reach_status.txt",last_error) end)
    end
end)
uevr.sdk.callbacks.on_script_reset(function() pcall(release) end)
end

-- Keep recent windows from both modes so switching views cannot overwrite the comparison.
do
    local frames,history={},{}
    local elapsed,settle,mode=0,2,nil
    uevr.sdk.callbacks.on_post_engine_tick(function(_,dt)
        if not dt or dt<=0 then return end
        local current=rig.first_person and (rig.active and "First person" or "Menu") or "Default UEVR"
        if mode~=current then
            mode,elapsed,frames,settle=current,0,{},2
        end
        if current=="Menu" then return end
        if settle>0 then settle=settle-dt; return end
        elapsed=elapsed+dt
        frames[#frames+1]=dt*1000
        if elapsed<10 then return end
        table.sort(frames)
        history[#history+1]=string.format("%s | %d frames | mean %.1f ms | p95 %.1f ms | worst %.1f ms",
            mode,#frames,elapsed*1000/#frames,frames[math.ceil(#frames*0.95)],frames[#frames])
        if #history>24 then table.remove(history,1) end
        pcall(function() fs.write("firegirl_v48_frame_times.txt",table.concat(history,"\n")) end)
        frames,elapsed={},0
    end)
end
