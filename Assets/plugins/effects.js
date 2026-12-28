/* @plugin
{
  "id": "builtin.effects",
  "name": "Эффекты",
  "version": "1.0-ios",
  "author": "Expressive Keyboard",
  "icon": "✨",
  "enabledByDefault": false,
  "config": [
    { "id": "sparks", "title": "Искры под пальцем", "type": "toggle", "default": true },
    { "id": "spark_color", "title": "Цвет искр", "type": "color", "default": "#FFB74D" }
  ]
}
*/
// iOS edition: only touch sparks. The liquid, shader and tilt effects of the Android mod need Android's GL overlay.
function apply() {
  if (kb.config("sparks")) kb.particles.set("sparks", { color: kb.config("spark_color"), emitOnTouch: 8, speed: 220, life: 0.9, size: 3 });
  else kb.particles.remove("sparks");
}
kb.on("option", apply);
kb.on("show", apply);
apply();
