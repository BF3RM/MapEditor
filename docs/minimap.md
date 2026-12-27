# Minimap

The map button in the toolbar, or **Window > Map**, opens the **Map** panel. Its **Minimap** tab makes the minimap from the level as it is now, on a map of the game and on a new map. It also changes the big map and the spawn screen.

![The tab after Make minimap](images/minimap-panel.jpg)

**Make minimap** takes 10 to 30 seconds. The editor looks at the level from above, finds the houses, walls, roads and water, and takes a photo. You can go on working meanwhile, and **Cancel** stops it. Then every player has the new minimap at once. Undo works as usual, and the minimap is in the save, in Test Build and in the built mod.

Press the button again when the level has changed. The minimap does not follow changes by itself.

![The minimap without and with the photo, and the big map](images/minimap-game.jpg)

## Choices

- **Own picture** takes a PNG or DDS file in place of the photo. It must cover the whole square of the minimap, with north at the top. The minimap shows it in shades of blue. The houses and roads still come from the level.
- **Photo** is how strong the photo or your picture is. Players see it only when the minimap type in their game options has a photo. The normal type of the game shows the houses, roads and water alone.
- **Houses and roads** shows or hides these shapes.

## Limits

- The minimap shows the same square of the level as before. A new map shows its whole size. Make the minimap again when **Map Settings** gives the map another size.
- A road is what sounds like asphalt under the feet, or concrete ground. A dirt road is only in the photo.
- Plants, rocks and camouflage nets have no shape.
