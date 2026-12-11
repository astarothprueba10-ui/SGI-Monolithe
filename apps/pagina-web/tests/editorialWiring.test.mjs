import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {extraerSlidesCmsPublicados,resolverSlidesCmsVisibles,promocionesCmsHabilitadas} from '../src/services/publicHero.ts';
const read=p=>readFileSync(new URL(p,import.meta.url),'utf8');
test('la versión publicada se consume en el carrusel y no modifica precios ni condiciones oficiales',()=>{
 const slides=[{title:'Anterior',eyebrow:'Antes',text:'Anterior',image:'/1.jpg'},{title:'Proyecto oficial',eyebrow:'Antes',text:'Condición oficial',image:'/2.jpg'},{title:'Pago oficial',eyebrow:'Antes',text:'Condición oficial',image:'/3.jpg'}];
 const response={codigo:'INICIO',revision:6,secciones:[{codigo:'HERO_PRINCIPAL',titulo:'Nuevo título',subtitulo:'Nueva frase',contenido:'Nuevo contenido',multimedia:[]},{codigo:'HERO_SLIDE_2_PROMO',subtitulo:'Nueva promoción',multimedia:[]}]};
 const result=resolverSlidesCmsVisibles(slides,extraerSlidesCmsPublicados(response),true,slides[0],promocionesCmsHabilitadas(undefined,undefined));
 assert.equal(result[0].eyebrow,'Nueva frase');assert.equal(result[1].eyebrow,'Nueva promoción');assert.equal(result[1].text,'Condición oficial');
});
test('la web y el backoffice apuntan al mismo endpoint público mediante sus respectivos proxies',()=>{
 const ctx=read('../src/contexts/EditorialContext.tsx'),back=read('../../backoffice/src/services/editorialSnapshot.ts'),hero=read('../src/components/home/HeroCarousel.tsx'),compose=read('../../../docker-compose.yml');
 assert.match(ctx,/\/api\/public\/paginas\/editorial\/inicio/);
 assert.match(back,/\/public\/paginas\/editorial\/inicio/);
 assert.match(read('../../backoffice/vite.config.ts'),/replace\(\/\^\\\/cms-api\/\s*,\s*'\/api'\)/);
 assert.match(hero,/usePublishedEditorial\(\)/);
 assert.doesNotMatch(hero,/obtenerSlidesCmsPublicados\(/);
 assert.match(compose,/VITE_CMS_HERO_PUBLICADO_ENABLED:-true/);
});
