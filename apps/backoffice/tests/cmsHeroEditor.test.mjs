import assert from 'node:assert/strict';
import test from 'node:test';
import {estadoHero,confirmarPublicacionHero,previewHero,fondoPublico} from '../src/services/cmsHeroEditor.ts';
const d={idBorrador:17,idPagina:1,revisionBase:3,revisionEdicion:1};
test('detecta conflicto de la captura sin aceptar la publicación',()=>{assert.equal(estadoHero(d,5,false),'DESACTUALIZADO');assert.equal(estadoHero(d,3,false),'BORRADOR');assert.equal(estadoHero(d,3,true),'SIN_GUARDAR');assert.equal(estadoHero(null,5,false),'PUBLICADO');assert.equal(estadoHero(d,null,false),'NO_VERIFICADO')});
test('solo acepta una confirmación consistente del servidor',()=>{assert.equal(confirmarPublicacionHero(d,{idBorrador:17,idPagina:1,revisionAnterior:3,revisionNueva:4}),true);assert.equal(confirmarPublicacionHero(d,{idBorrador:17,idPagina:1,revisionAnterior:5,revisionNueva:6}),false)});
test('vista previa proyecta texto sin guardarlo',()=>{const s={titulo:'Actual',subtitulo:'Frase',contenido:'Texto'};const v={...s,titulo:'Nuevo'};assert.deepEqual(previewHero(s,v).titulo,{actual:'Actual',borrador:'Nuevo',modificado:true});assert.equal(s.titulo,'Actual')});
test('solo utiliza una imagen publicada HTTPS sin credenciales',()=>{const p=url=>({codigo:'INICIO',secciones:[{codigo:'HERO_PRINCIPAL',multimedia:[{usoMultimediaCodigo:'FONDO',urlPublica:url}]}]});assert.equal(fondoPublico(p('https://example.com/foto.jpg'),'HERO_PRINCIPAL'),'https://example.com/foto.jpg');assert.equal(fondoPublico(p('https://example.com/cms-drafts-private/foo'),'HERO_PRINCIPAL'),null)});
