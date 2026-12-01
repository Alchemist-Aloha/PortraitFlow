# PortraitFlow design

Document photo workbench. Use restrained steel-blue on neutral Material 3 surfaces. The photo is the color reference, not the UI.

| Token | Role |
| --- | --- |
| `#2B5B84` | Material seed; neutral light/dark schemes |
| `#1C1E21` | Optical matte in camera and editor, independent of appearance |
| `#1B3447` | Physical-dimension blueprint field |
| `#A8D8F5` | Diagram stroke and measurement rules on that field |
| `#9E9E9E` | Printed trim lines; 0.25 pt |
| Inter, tabular figures | Labels, controls, numeric readouts |

The home screen makes document size concrete in a diagram beside the capture/import work. That measurement language carries through crop rails and into a centered sheet preview. Keep app actions and diagrams separate from the portrait. Use tonal grouping and outlines in the app, elevation only for rendered paper.

Below 600 dp, the editor uses a draggable inspector and a bottom export action. At 600–839 dp, put controls next to the canvas; from 840 dp, keep the inspector 320 dp wide. The workbench guides are informational estimates, not certification.
