# Kubai Icons, cut down

The outline icons of [Kubai Icons](https://github.com/kubai087/kubai-icons) 0.24.2, with only the code needed to draw them still. The app draws them with `KubaiLineIcon`; the website reads the same `line.json` (`web/html.js`).

`Sources/KubaiIcons/Resources/line.json` is upstream's file with the stroke weights 1.5 and 2 and the outline layers kept, and everything for motion, fills and other styles removed. Each icon is on a line of its own, so one icon can be decoded without reading the rest.

License: MIT, see [LICENSE](LICENSE).
