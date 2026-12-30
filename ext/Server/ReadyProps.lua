-- The prefabs of ready-made targets, pickups, cameras and explosive props (PrefabBuilder).
local ReadyProps = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local GamePartitions = require 'GamePartitions'
local ModePrefabs = require 'ModePrefabs'
local PrefabBuilder = require 'PrefabBuilder'
local ReadySpawns = require 'ReadySpawns'

local Append, Each, Event, Output = PrefabBuilder.Append, GamePartitions.Each, PrefabBuilder.Event, PrefabBuilder.Output

function ReadyProps.Target(p_Map, p_Object)
	local s_Target = p_Map:Prefab(p_Object.id, p_Object.asset, p_Object)

	-- The game's target lies down at first. The state stands it up on every client, also on one that joins later.
	local s_Up = p_Map:Add(p_Object.id .. ' up', { ['$type'] = 'SyncedBoolEntityData' })
	local s_Start = p_Map:Add(p_Object.id .. ' stand', {
		['$type'] = 'DelayEntityData', Realm = 'Realm_Server', Delay = 0.1, AutoStart = true, RunOnce = true
	})
	p_Map:Connect(Output(s_Start, 'Out'), s_Up, Id('SetTrue'))
	p_Map:Connect(Output(s_Up, 'OnTrue'), s_Target, Id('Activate'), PrefabBuilder.TO_BOTH)
	p_Map:ActionOf(p_Object, 'stand', s_Up, 'SetTrue')
	p_Map:OutputOf(p_Object, 'fall', s_Target, 'Finished')

	local s_Hit = Output(s_Target, 'Finished')
	p_Map:Connect(s_Hit, s_Up, Id('SetFalse'))

	if p_Object.v.again then
		p_Map:Connect(p_Map:After(p_Object.id .. ' reset', s_Hit, p_Object.v.delay), s_Up, Id('SetTrue'))
	end
end

function ReadyProps.Pickup(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Copy = p_Map:Copy(p_Object.id .. ' pickup', 'pickup_' .. p_Object.id, p_Map:Open(p_Object.asset))
	local _, s_Marker = Each(s_Copy, 'MapMarkerEntityData')()
	s_Marker.Enabled, s_Marker.IsVisible = s_Values.marker, s_Values.marker

	if s_Values.kind == 'ammo' then
		local _, s_Crate = Each(s_Copy, 'AmmoCrateEntityData')()
		s_Crate.Radius, s_Crate.RefillDelay = s_Values.radius, s_Values.refill
	else
		local _, s_Pickup = Each(s_Copy, 'WeaponUnlockPickupEntityData')()
		s_Pickup.DisplayInMiniMap, s_Pickup.InteractionRadius = s_Values.marker, s_Values.reach

		for _, l_Wait in Each(s_Copy, 'DelayEntityData') do
			if l_Wait.Realm == 'Realm_Server' then
				l_Wait.Delay = s_Values.again
			end
		end
	end

	p_Map:Reference(p_Object.id, s_Copy, p_Map:At(p_Object))
end

---A camera that a connection shows. Deployment cameras only change those of the mode.
function ReadyProps.Camera(p_Map, p_Object)
	if not p_Map:HasInput(p_Object) then
		return
	end

	local s_Camera = p_Map:Add(p_Object.id, {
		['$type'] = 'CameraEntityData', Transform = p_Map:At(ReadySpawns.ViewPlace(p_Object)), Enabled = true, Priority = 2,
		NameId = p_Object.id, Fov = p_Object.v.fov
	})
	local s_State = p_Map:Sync(p_Object, false, { 'show', 'back' }, s_Camera, { 'TakeControl', 'ReleaseControl' })

	if p_Object.v.time > 0 then
		p_Map:Connect(p_Map:After(p_Object.id .. ' back', Output(s_State, 'OnTrue'), p_Object.v.time), s_State, Id('SetFalse'))
	end
end

---Gives a prop an event that destroys it and one that tells when it is destroyed.
local function AddPropConnections(p_Map, p_Object, p_Copy, p_Part)
	local s_Blueprint = GamePartitions.Root(p_Copy)
	local s_Interface = Each(p_Copy, 'InterfaceDescriptorData')()

	if s_Interface == nil then
		s_Interface = p_Map:Key(p_Object.id .. ' interface')
		p_Copy.Instances[s_Interface] = { ['$type'] = 'InterfaceDescriptorData' }
		s_Blueprint.Descriptor = PrefabBuilder.Ref(p_Copy.PartitionGuid, s_Interface)
	end

	local s_Self, s_Part = PrefabBuilder.Ref(p_Copy.PartitionGuid, s_Interface), PrefabBuilder.Ref(p_Copy.PartitionGuid, p_Part)
	Append(p_Copy.Instances[s_Interface], 'InputEvents', { Id = Id('Explode') })
	Append(p_Copy.Instances[s_Interface], 'OutputEvents', { Id = Id('OnDestroyed') })
	Append(s_Blueprint, 'EventConnections', Event(Output(s_Self, 'Explode'), s_Part, Id('MoveToNextHealthState')))
	Append(s_Blueprint, 'EventConnections', Event(Output(s_Part, 'OnDestroyed'), s_Self, Id('OnDestroyed')))
end

---Takes the elements out of an array for which p_IsOut is true.
local function Remove(p_List, p_IsOut)
	for i = #(p_List or {}), 1, -1 do
		if p_IsOut(p_List[i]) then
			table.remove(p_List, i)
		end
	end
end

---Sets the explosion of a prop, or takes it out.
local function SetBlast(p_Map, p_Object, p_Copy, p_Part)
	local s_Values = p_Object.v
	local s_Id, s_Blast = Each(p_Copy, 'ExplosionEntityData')()

	if not s_Values.explodes then
		if s_Id ~= nil then
			Remove(p_Copy.Instances[p_Part.HealthStates[#p_Part.HealthStates].InstanceGuid].Objects, function(p_Reference)
				return p_Reference.InstanceGuid == s_Id
			end)
		end

		return
	end

	-- The crate has no explosion and only one state. It gets the explosion of the barrel in a second one.
	if s_Id == nil then
		local s_Barrel = PrefabBuilder.Moved(p_Map:Open(ModePrefabs.BARREL), p_Copy.PartitionGuid, '')
		s_Blast = select(2, Each(s_Barrel, 'ExplosionEntityData')())
		s_Id = p_Map:Key(p_Object.id .. ' blast')
		p_Copy.Instances[s_Id] = s_Blast

		local s_Broken = p_Map:Key(p_Object.id .. ' broken')
		p_Copy.Instances[s_Broken] = {
			['$type'] = 'HealthStateData', PartIndex = 0xFFFFFFFF, PhysicsEnabled = true, Health = 0, CopyDamageToBanger = false,
			CanSupportOtherParts = false, Objects = { PrefabBuilder.Ref(p_Copy.PartitionGuid, s_Id) }
		}
		Append(p_Part, 'HealthStates', PrefabBuilder.Ref(p_Copy.PartitionGuid, s_Broken))
	end

	s_Blast.BlastDamage, s_Blast.BlastRadius, s_Blast.InnerBlastRadius = s_Values.blast, s_Values.radius, s_Values.inner
end

function ReadyProps.Explosive(p_Map, p_Object)
	local s_Copy = p_Map:Copy(p_Object.id .. ' prop', 'prop_' .. p_Object.id, p_Map:Open(p_Object.asset))
	local s_Blueprint = GamePartitions.Root(s_Copy)
	local s_PartId, s_Part = Each(s_Copy, 'PartComponentData')()
	s_Part.IsNetworkable = true
	s_Blueprint.NeedNetworkId, s_Blueprint.InterfaceHasConnections, s_Blueprint.AlwaysCreateEntityBusServer = true, true, true
	AddPropConnections(p_Map, p_Object, s_Copy, s_PartId)

	-- The barrel burns for a random time between the hit and the explosion.
	if #s_Part.HealthStates > 2 then
		table.remove(s_Part.HealthStates, 2)
		Remove(s_Blueprint.EventConnections, function(p_Wire) return p_Wire.SourceEvent.Id == Id('OnHealthState1') end)
	end

	s_Copy.Instances[s_Part.HealthStates[1].InstanceGuid].Health = p_Object.v.health
	SetBlast(p_Map, p_Object, s_Copy, s_Part)
	PrefabBuilder.KeepReached(s_Copy)

	local s_Prop = p_Map:Reference(p_Object.id, s_Copy, p_Map:At(p_Object))
	p_Map:ActionOf(p_Object, 'explode', s_Prop, 'Explode')
	p_Map:OutputOf(p_Object, 'break', s_Prop, 'OnDestroyed')
end

return ReadyProps
