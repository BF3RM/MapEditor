# Border, time to return and flight height

The map button in the toolbar, or **Window > Map**, opens the **Map** panel. Its **Border** tab changes the combat area of the loaded game mode, on a map of the game and on a new map. Every author sees a change at once, undo works as usual, and the change is in the save, in Test Build and in the built mod.

![The panel and the border in the level](images/map-border-panel.jpg)

## Change the border

The thick line in the level is the border that you edit. Thin lines are the other borders of the same stage. When fog hides the map from above, choose the view mode **Diffuse** at the top right.

- Drag a corner. Everything is one undo step from the click to the release.
- Click a side to add a corner. **Delete** removes the selected one. A border has at least three.
- Type the place of the selected corner in the panel.
- **Draw new** replaces the border with the corners that you click. **Enter** closes it, **Escape** cancels.
- **Copy** and **Paste** take a border to another team, game mode or level.

**Border of** chooses the team. In Rush, **Stage** chooses the stage, and each stage has a border for the attackers and one for the defenders. Many borders have the same corners. **Change matching borders together** changes all of them, so turn it off when a team or a stage needs its own.

**Outside the border** lists flags and spawns that the border leaves out. A click shows them.

The red part of the minimap and of the spawn screen follows the border.

![The big map after a change](images/map-border-minimap.jpg)

## Aircraft

On most large maps of the game, vehicles from some spawns have a larger border of their own. **For > Aircraft** edits it. A mode without one does not get this choice, because the game connects vehicles with their border only when a level loads. The flight height still limits aircraft there.

## Time to return and flight height

**Time to return** is how long a player can stay outside before he dies, in seconds. It is one number for the whole mode.

You can stay outside the border in the editor, in Play and in Test Build. To check the countdown, play the built mod on a server that enforces the border.

Aircraft lose power above the **Flight height**, and 50 m higher they have none. The height is measured from 0, not from the ground. Thin lines in the level show the border at this height.

## Limits

- Conquest on some maps of the game, and new maps from an older version of the editor, have no picture for the red part of the minimap. Their border works, but the minimap does not change.
- The red part of a new map fits its size. Change the border again when **Map Settings** gives the map another size.
