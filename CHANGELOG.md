# Changelog

## Unreleased

- Tabs can be dragged to a new place in the tab strip, as in Chrome: the tab taken is selected at once and follows the pointer, the others step aside once it passes half of them, and on release it glides into its slot. Dragging a tab no longer moves the window; the empty part of the strip still does.
- Closing a tab: the title of the tab that slides into its place moves in one piece with it and no longer lands with a bounce. The title's weight change (regular to medium as that tab becomes the selected one) was animated together with the slide and made the text slip inside the tab; now both weights are laid out and only cross-fade.
- An unselected tab under the pointer shows the selected tab's own shape (same top, corners and feet) in a faint tint, instead of a smaller inset rectangle.
