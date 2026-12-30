# Tutorial: a shooting range

You make a new map for Battlefield 3 from an empty field. It is a shooting range with three lanes, targets at 10, 25, 50 and 100 metres, a roof and a bank of earth behind the targets.

![The finished shooting range in the game](images/range-done.png)

The picture shows the range with all extras.

You do not need to know the editor, and you do not write any code. All names and numbers are in the text, so you only type them.

**The shooting range, in this order:**

- [Get ready](#get-ready)
- [Part 1: Make the map](#part-1-make-the-map)
- [Part 2: Place the first object](#part-2-place-the-first-object)
- [Part 3: Build one lane](#part-3-build-one-lane)
- [Part 4: Copy the lane](#part-4-copy-the-lane)
- [Part 5: Put up the walls and the signs](#part-5-put-up-the-walls-and-the-signs)
- [Part 6: Make the bank of earth](#part-6-make-the-bank-of-earth)
- [Part 7: Move the start positions](#part-7-move-the-start-positions)
- [Part 8: Targets that stand up again](#part-8-targets-that-stand-up-again)
- [Part 9: Play it](#part-9-play-it)

**Extras:**

- [Extra 1: Evening light](#extra-1-evening-light)
- [Extra 2: An entrance](#extra-2-an-entrance)
- [Extra 3: A path](#extra-3-a-path)

**At the end:**

- [Give the range to the players](#give-the-range-to-the-players)
- [If something looks wrong](#if-something-looks-wrong)

## Get ready

**Goal:** the editor is open in the game.

You need Battlefield 3 with VU, and a VU server that you may join, with the editor on it. The editor is a mod with the name `MapEditor`.

1. Start the game and join the server. It does not matter which map is open.
2. Press **F1**.

These are the parts of the window:

- **At the top** are the menus. **F1** beside them switches between the editor and the game.
- **On the left** is the **Outliner**, the list of the things in the level.
- **In the middle** is the level. Hold the right mouse button and move the mouse to look around. With the button held, **W**, **A**, **S** and **D** fly.
- **On the right** is **Details**. It shows the settings of what you picked.

**You should see now:** the window of the editor with the level in the middle.

## Part 1: Make the map

**Goal:** an empty field that is your own map.

1. Choose **File > New Map**.
2. Beside **Name**, type `Shooting Range`. The **File name** fills itself.
3. Click the size **256**.
4. Leave only **Team Deathmatch** switched on. In this mode you can put all players behind the tables.

![The window New map](images/range-new-map.png)

5. Press **Create**. The new map loads, which can take a minute. The editor opens again by itself.

**You should see now:** an empty field of sand, seen from above. Its ground is at the height 64, so nearly every object in this tutorial has 64 as its middle number. The green symbols are the start positions of the players. You move them in Part 7.

## Part 2: Place the first object

**Goal:** a wooden wall stands in the level.

The **Content Browser** lists every object of the game, also those of other maps.

1. Choose **Window > Content Browser**. It opens at the bottom.
2. Click **All maps** on the left, and **List** on the right.
3. In the search field, type `shoothousewall` and click the row **shoothousewall_01_5m**. After a moment you see a picture of it. The rows that start with `shoothousewalls` are other walls.

![The wall in the Content Browser](images/range-browser.png)

4. Press **Place**, at the bottom right. The first object can take a few seconds, because the editor takes it out of the files of the game.
5. In **Details**, click the field **X** beside **POSITION** and type `-6`. Press **Tab**, type `64`, press **Tab**, type `64` and press **Enter**.
6. Press **F**. The view goes to the wall.

![The first wall](images/range-first-wall.png)

**You should see now:** the wall in the level, and one row below **Custom** in the **Outliner**.

## Part 3: Build one lane

**Goal:** a wall, a table and a box of ammunition.

Every object goes into the level as the wall did: search, click the row, press **Place** and type the position. Place these two:

| Search for | Click the row | X | Y | Z | Rotation Y |
| --- | --- | --- | --- | --- | --- |
| `militarytable` | militarytable_01 | -4 | 64 | 60 | 90 |
| `ammobox` | ammobox_02 | -4.5 | 65.2 | 60 | 20 |

The search field keeps the old word. Click it and type the next one. The click selects the old word, so your text replaces it.

The box stands on the table, so its Y is 65.2: the ground at 64, and 1.2 metres for the table. **Details** shows the size of an object below its position.

![The box on the table](images/range-box-on-table.png)

If you made a mistake, press **Ctrl Z**.

**You should see now:** three rows below **Custom** in the **Outliner**.

## Part 4: Copy the lane

**Goal:** three lanes next to each other.

A prefab is a group of objects with a name. You place it as if it was one object.

1. In the **Outliner**, click **ShootHouseWall_01_5m**.
2. Tick the small boxes in front of the other two objects. At the bottom of the Outliner you see **3 selected**.
3. Choose **Prefabs > Prefab library**.
4. Below **New prefab**, click the field **Name of the new prefab**, type `Lane` and press **From selection**. The three objects are now one row, **Lane**, in the **Outliner**.

![The prefab Lane](images/range-prefab-saved.png)

5. Press **Place** in the panel **Prefab**. A second lane appears, and it is already picked.
6. In **Details**, type the position `-2`, `64`, `64`.
7. Press **Place** again and type the position `2`, `64`, `64`.
8. The last lane needs a wall on its other side. Place one more **shoothousewall_01_5m** at `6`, `64`, `64`.
9. Now the roof. Search for `vehicleshed` and place **vehicleshed_medium** at `0`, `64`, `62`. Press **F** to see it.

![The lanes under the roof](images/range-roof.png)

**You should see now:** a white roof with four walls and three tables under it.

## Part 5: Put up the walls and the signs

**Goal:** a wall on each side, and a sign at each distance.

**The walls**

1. Search for `hesco` and place **hescomil07_02_row** at `-10`, `64`, `50`.
2. Click the tab **Level** and press **Ctrl D**. This makes a copy at the same place.
3. In **Details**, type `40` for **Z**.
4. Repeat steps 2 and 3 for `30`, `20`, `10`, `0`, `-10`, `-20`, `-30` and `-40`. The wall has 10 parts now.
5. Click the tab **Outliner** on the left. Type `hesco` in its search field and tick the box in front of **Custom**. This ticks all rows that you see: **10 selected**.
6. Click the tab **Level**, press **Ctrl D** and type `10` for **X**. This is the wall on the other side.

![The two walls](images/range-walls.png)

**The signs**

7. Search the Content Browser for `signtraffic` and place **signtraffic_01a_mp12_prefab** at `-7`, `64`, `50`. Beside **ROTATION**, type `180` for **Y**.
8. Copy it as you copied the wall, and type `35` for **Z**. Make two more copies at `10` and `-40`.

The signs look at the shooter. To see their front, hold the right mouse button, turn the view around and press **F**.

All four signs say 50. This is right only for the third one. The others get a colour for their distance.

9. In the **Outliner**, search for `signtraffic`. Click the small arrow in front of the first sign, and then **SignsTraffic_01A_MP12** below it.
10. In **Details**, press **Open material**. A window with many boxes covers the level. You need only the colours in **Details**.
11. Click the colour below **Color2**. Click the field **Hex**, type `2f9e44` and press **Apply**. This is the ring.
12. Do the same with the colour below **Color3** and `e3e3e3`. The number is as white as the sign now.

![The colour window](images/range-colour-picker.png)

13. Do the same with the second sign (`2f6fd0`) and with the fourth (`f0a020`).
14. Click the tab **Level** and press **Ctrl S** to save.

![The green sign at 10 metres](images/range-sign-green.png)

**You should see now:** a green sign at 10 m, a blue one at 25 m, the red 50 at 50 m and an orange one at 100 m.

## Part 6: Make the bank of earth

**Goal:** a hill at the end of the range stops the bullets.

1. In the **Outliner**, search for `signtraffic`, click the last sign and press **F**.
2. Hold the right mouse button. Look down and fly back with **S**, until you see the end of both walls and the ground behind them.
3. Click the tab **Level** and press **T**. The brush is on: a green ring follows the mouse, and the panel **Terrain** opens on the left.
4. Leave **Raise** switched on. Click the number beside **Radius**, type `8` and press **Enter**. Set **Strength** to `6` in the same way. Check that the panel shows **8.0** and **6.0** before you paint.
5. Put the mouse on the ground behind the walls. The whole ring must stay behind their ends, or the hill covers the last targets.
6. Hold the left mouse button. Paint from one wall to the other and back again, in about 7 seconds. The hill grows as long as you hold the button. If it is too high or covers the ends of the walls, press **Ctrl Z** and paint faster.

![The bank behind the ends of the walls](images/range-bank.png)

7. Click **Smooth** and paint over the hill once. It looks more natural then.
8. Press **Esc** to switch the brush off, and **Ctrl S** to save.

**You should see now:** a hill that is higher than the walls.

## Part 7: Move the start positions

**Goal:** all players start behind the tables and look at the targets.

A new map has 32 start positions in four zones, all over the field. You keep one zone.

1. Click the tab **Outliner** and clear its search field. Open **Vanilla**, **TeamDeathMatch** and **Objects** with the small arrows.
2. Click the name **zone 2**, so that nothing else is picked. Then tick the boxes of **zone 2**, **zone 3** and **zone 4**. At the bottom you see **24 selected**. With another number, **Delete** removes more than the zones.

![The three zones that go away](images/range-zones.png)

3. Press **Delete**.
4. Open **zone 1**. Click each position in it and type these numbers in **Details**:

| Start position | X | Y | Z | Rotation Y |
| --- | --- | --- | --- | --- |
| zone_1_spawn_1 | -4 | 64 | 64 | 180 |
| zone_1_spawn_2 | 0 | 64 | 64 | 180 |
| zone_1_spawn_3 | 4 | 64 | 64 | 180 |
| zone_1_spawn_4 | -8 | 64 | 74 | 180 |
| zone_1_spawn_5 | -4 | 64 | 74 | 180 |
| zone_1_spawn_6 | 0 | 64 | 74 | 180 |
| zone_1_spawn_7 | 4 | 64 | 74 | 180 |
| zone_1_spawn_8 | 8 | 64 | 74 | 180 |

![A start position in Details](images/range-spawns.png)

In the level, each start position is a green symbol. The one that you picked is orange, and its line shows where the player looks. With the rotation 180 the players look at the targets.

**You should see now:** eight rows in **zone 1**, and no other zone.

## Part 8: Targets that stand up again

**Goal:** a target falls when you hit it, and stands up again after about 10 seconds.

The targets of the game lie on the ground until something tells them to stand up. You build this once, for one target. Then you copy it.

**The first target**

1. Search the Content Browser for `poppertarget`. Place **poppertarget_figure** at `-5`, `64`, `50`.
2. Choose **Prefabs > Prefab library**. Below **New prefab**, type `popup target` and press **From selection**. The target is now a prefab.
3. In the **Outliner**, search for `popup` and click **popup target**.
4. In **Details**, press **Open Blueprint**. You see the target as a box with the points **Activate** and **Finished**.
5. Click with the right mouse button on an empty place, type `delay` and click **Delay**. In **Details**, type `3` for **Delay**.
6. Drag a line from **Finished** of the target to **In** of the Delay. Drag another one from **Out** of the Delay to **Activate** of the target. Now the target stands up about 10 seconds after a hit: the target itself waits before **Finished**, and the Delay adds 3 seconds.
7. Add a second **Delay** in the same way. Type `1` for **Delay** and tick **Auto Start**. Drag a line from its **Out** to **Activate** of the target. Now the target stands up when the round starts.

![The target and its two delays](images/range-target-logic.png)

**The other targets**

8. Click the tab **Level**, and then **popup target** in the **Outliner**.
9. Copy it as you copied the walls: click the tab **Level**, press **Ctrl D** and type the position `-3`, `64`, `35`. Make two more copies at `-4.5`, `64`, `10` and at `-3.5`, `64`, `-40`.
10. In the **Outliner**, click the first **popup target** and tick the boxes of the other three. You see **4 selected**.
11. Click the tab **Level**, press **Ctrl D** and type `-1` for **X**. These are the targets of the second lane.
12. Do the same once more with `3` for **X**. Then click the tab **Level** and press **Ctrl S**.

![The targets in the test](images/range-targets.png)

In the editor the targets lie on the ground. They stand up only in the test and in the finished map.

**You should see now:** twelve rows with the name **popup target** in the **Outliner**.

## Part 9: Play it

**Goal:** you stand on the range with a weapon.

1. Choose **File > Test Build**. The editor saves the map, builds it and loads it. This takes about a minute.
2. When you see the screen **Deploy**, press **Deploy**.

![The view from the first lane](images/range-play.png)

3. Walk to a table and shoot. A target falls when you hit it, and stands up again after about 10 seconds.

![A hit at 25 metres: the target falls and stands up again](images/range-hit.png)

4. Press **F1**, and then **Return to Editing** at the top. Your map loads again.

**You should see now:** the editor with your map, as before the test.

## Extra 1: Evening light

**Goal:** a low, warm sun.

1. Choose **Window > Light**.
2. Type these values below **Sun** in the panel **Light**:

| Setting | Value | What it does |
| --- | --- | --- |
| Direction | 330 | Where the light comes from |
| Height | 16 | How high the sun stands |
| Strength | 3 | How bright the sun is |

3. Click the colour. Click the field **Hex**, type `ffb070` and press **Apply**.
4. Press **Ctrl S** to save.

![The panel Light](images/range-light.png)

**You should see now:** the ground is warm and yellow, and the shadows are long. Every change shows at once.

## Extra 2: An entrance

**Goal:** a fence with a gate behind the range, a booth and two parked cars.

After a test, the Content Browser shows other objects. Click **All maps** and **List** again. Then place these objects as in [Part 3](#part-3-build-one-lane). Where you see more than one X, place the object once and copy it with **Ctrl D**.

| Search for | Click the row | X | Y | Z |
| --- | --- | --- | --- | --- |
| `borderfence 512` | borderfence_01_512 | -12.8, -7.7, 7.7 and 12.8 | 64 | 84 |
| `securitybooth` | securitybooth_01 | -3.5 | 64 | 86.5 |
| `civiliancar 03` | civiliancar_03 | 9 and 13 | 64 | 90 |
| `lamppostbig` | lamppostbig_01_nolight | 15 and -15 | 64 | 80 |
| `shippingcontainersmall` | shippingcontainersmall_01 | 14 | 64 | 72 |

Press **Ctrl S** to save.

![The entrance](images/range-entrance.png)

**You should see now:** a fence with an opening in the middle, and the booth beside it.

## Extra 3: A path

**Goal:** dark ground from the gate to the roof.

1. Fly to a place above the roof, so that you see the gate and the cars.
2. Click the tab **Level** and press **T**.
3. In the panel **Terrain**, click **Asphalt** and then **Paint selected layer**.
4. Type `3` for **Radius** and `100` for **Strength**, as in [Part 6](#part-6-make-the-bank-of-earth).
5. Hold the left mouse button and paint slowly from the gate to the roof.
6. Paint the parking place under the cars in the same way.

![The path and the parking place in the editor](images/range-paint.png)

The ground changes a few seconds after the brush. If two parts of the path do not touch, paint once more between them.

7. Press **Esc** and **Ctrl S**.

**You should see now:** dark asphalt from the gate to the roof.

![The path in the test](images/range-path.png)

## Give the range to the players

**Goal:** the map runs on a server without the editor.

1. Choose **File > Save and Build Mod**. The window says where the mod is and how to install it.

![The finished mod](images/range-built.png)

2. Copy the folder `mapeditor_shooting_range` from `Admin/Authoring/builds` to `Admin/Mods` of the server.
3. Add the line `mapeditor_shooting_range` to `Admin/ModList.txt`.
4. Add the line `Shooting_Range TeamDeathMatch0 1` to `Admin/MapList.txt`.
5. Start the server again.

Do you want to play alone? The game waits for more players before a round starts. Add the line `vu.DisablePreRound true` to `Admin/Startup.txt` before you start the server.

**You should see now:** the server loads your map. The players need only the game, not the editor.

## Share one weapon or vehicle

Open the weapon or vehicle you made and choose **Build Mod** by its name. The editor saves the project and builds just that item with the files it uses. Copy the folder and add it to the mod list as in steps 2 and 3 above.

A weapon keeps the kits you added it to. You can leave it out of all kits. A vehicle has no place until another mod or map gives it one. The level must have the game content the item uses.

To use the mod in another project, install it alongside MapEditor. Open **Weapons** or **Vehicles**, choose the item marked **Mod**, and add it to a kit or choose where it goes. Install the same mod alongside the map you build. A new build of the item keeps its identifiers.

To give someone a copy they can edit, choose **Export Copy** in the document. Take the zip from `Admin/Authoring/projects` on the server and put it in that folder on the other server. In the destination project, choose **File > Import Copy** and select the zip. The editor saves the project first and reloads the level for everyone. If it finds an earlier copy, choose **Replace** to discard local changes to the item or **Cancel** to keep them. If another item has the same name, rename it first. To use the copy when the mod is installed, remove the mod from the server first.

## If something looks wrong

| What you see | What helps |
| --- | --- |
| The browser offers **Save and Reload** for an object | A few objects cannot load while the level runs. Press the button, and place the object after the level has loaded |
| An object lies far away after **Place** | This is normal. Type its position in **Details**, then press **F** |
| A green or purple ring follows the mouse | The brush for the ground is on. Press **Esc** |
| The game shows **Waiting for players** and no round starts | Add the line `vu.DisablePreRound true` to `Admin/Startup.txt` of the server and start it again |
| A target does not stand up in the test | Click the target in the **Outliner** and press **Open Blueprint**. Compare the lines with the picture in Part 8 |
| The last targets are not there | The hill covers them. Click them in the **Outliner** and type a higher number for **Z**, for example `-30` |
| All four signs have the same number | This is right. The game has only a sign with 50. Use the colours |
