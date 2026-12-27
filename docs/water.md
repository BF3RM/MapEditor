# Water

The page **Water** of the panel **Map** adds a sea and lakes to a level, on a stock map as on a new one. Players swim and boats float in the water that you see. It is the same in **Test Build** and in the finished mod.

![A lake with its outline and the page Water](images/water-lake.png)

- **Add sea** puts water around and below the whole map.
- **Draw lake**: click each corner on the ground, then press Enter. The lake starts at the lowest ground along its outline.
- Click a water in the list to change it. The corners of a lake can then be dragged in the view. Click a side to add a corner. Delete removes the selected one.
- **Water of this level** turns off the water of a stock map. Its puddles and fountains go too. To change the height of a stock sea, turn it off and add a sea.

The ground does not change. Water shows where the ground is lower, so dig the bed of a lake with the [terrain tools](terrain-editing.md).

| Value | Meaning |
| --- | --- |
| Look | How the game draws the water: one of seven looks from its maps. Another look takes back the color, clarity and waves. |
| Height | Height of the surface. |
| Color | The color of the water itself. The reflection keeps the color of the sky, so the color shows best from above. The look Bright shows little of it. |
| Clarity | How deep the ground can be seen. The looks River and Calm do not have it. |
| Waves | 100% is as in the game, 0% is flat. |

![The looks](images/water-looks.png)

## Limits

- Each water is flat. A river with a slope is not possible.
- Between 64 and 128 m, heights go in steps of 0.0625 m. Corners that are more than 1 km from the middle of the map move by up to 1 m.
- On some stock maps, waves near the shore and water far away are objects. They stay when you turn off the water of the level. Delete them like other objects.
- Water fills everything below its height inside its outline, also a cellar.
