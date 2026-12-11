const assert = require('node:assert/strict');
const test = require('node:test');
const { evaluarContrasena, indicadorContrasena, indicadorConfirmacion, errorNuevaContrasena } = require('../src/lib/passwordPolicy.ts');

test('contraseña vacía no muestra cumplimiento ni error antes de guardar', () => {
  assert.equal(indicadorContrasena('').progreso, 0);
  assert.equal(indicadorContrasena('').tono, 'neutral');
  assert.equal(indicadorConfirmacion('', '').tono, 'neutral');
});
test('falta mayúscula: avance parcial y confirmación amarilla', () => {
  const value = 'ejemplo123!';
  assert.deepEqual(evaluarContrasena(value).faltantes, ['una mayúscula']);
  assert.equal(indicadorContrasena(value).tono, 'warning');
  assert.equal(indicadorContrasena(value).progreso, 80);
  assert.equal(indicadorConfirmacion(value,value).tono, 'warning');
  assert.match(errorNuevaContrasena(value), /mayúscula/);
});
test('cumplimiento completo y confirmación diferente o igual', () => {
  const value = 'Ejemplo123!';
  assert.equal(errorNuevaContrasena(value), null);
  assert.equal(indicadorContrasena(value).progreso, 100);
  assert.equal(indicadorConfirmacion(value,'otra').tono,'danger');
  assert.equal(indicadorConfirmacion(value,value).tono,'success');
});
test('longitud y caracteres Unicode coherentes con Java', () => {
  assert.equal(evaluarContrasena('Árbol123!').valido,true);
  assert.equal(evaluarContrasena('Árbol1234').valido,false);
  assert.equal(evaluarContrasena('Ej1!').valido,false);
  assert.equal(evaluarContrasena('Aa1!'+'x'.repeat(68)).valido,true);
  assert.equal(evaluarContrasena('Aa1!'+'x'.repeat(69)).valido,false);
});
