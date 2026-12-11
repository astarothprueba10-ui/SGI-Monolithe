import type {BorradorCms} from './webContentDraftService';
import type {ContenidoPreview,SeccionCmsPreview} from './cmsPreview';
import type {CamposPromoCms} from './cmsSlideDraft';
export const HERO_CODES=['HERO_PRINCIPAL','HERO_SLIDE_2_PROMO','HERO_SLIDE_3_PROMO'] as const;
export function estadoHero(draft:BorradorCms|null,revision:number|null,dirty:boolean){
 if(dirty)return 'SIN_GUARDAR';
 if(draft&&revision===null)return 'NO_VERIFICADO';
 if(draft&&revision!==draft.revisionBase)return 'DESACTUALIZADO';
 return draft?'BORRADOR':'PUBLICADO';
}
export function confirmarPublicacionHero(d:BorradorCms,r:{idBorrador:number;idPagina:number;revisionAnterior:number;revisionNueva:number}){
 return r.idBorrador===d.idBorrador&&r.idPagina===d.idPagina&&r.revisionAnterior===d.revisionBase&&r.revisionNueva===d.revisionBase+1;
}
export function previewHero(s:SeccionCmsPreview,v:CamposPromoCms):ContenidoPreview{
 const field=(key:keyof CamposPromoCms)=>({actual:s[key]??'',borrador:v[key],modificado:(s[key]??'')!==v[key]});
 return {titulo:field('titulo'),subtitulo:field('subtitulo'),contenido:field('contenido')};
}
export function fondoPublico(data:unknown,code:string):string|null{
 if(!data||typeof data!=='object'||!('codigo' in data)||data.codigo!=='INICIO'||!('secciones' in data)||!Array.isArray(data.secciones))return null;
 const section=data.secciones.find(s=>s?.codigo===code&&s.visible!==false&&s.activo!==false);
 if(!section||!Array.isArray(section.multimedia))return null;
 const media=section.multimedia.filter((m:unknown)=>m&&typeof m==='object'&&'usoMultimediaCodigo' in m&&m.usoMultimediaCodigo==='FONDO');
 for(const m of media.length?media:section.multimedia){try{const u=new URL(m.urlPublica);if(u.protocol==='https:'&&!u.username&&!u.password&&!decodeURIComponent(u.pathname+u.search+u.hash).toLowerCase().includes('cms-drafts-private')&&!/[?&](token|apikey|authorization)=/i.test(u.search))return u.href;}catch{}}
 return null;
}

/** Verifica la revisión y los textos de la publicación desde el endpoint público, no desde el borrador. */
export function verificarHeroPublicado(data:unknown,revision:number,changes:readonly {codigo:string;textos:readonly {campo:string;nuevo:string}[]}[],imageCodes:readonly string[]=[],previous:unknown=null):boolean{
 if(!data||typeof data!=='object'||!('codigo' in data)||data.codigo!=='INICIO'||!('revision' in data)||data.revision!==revision||!('secciones' in data)||!Array.isArray(data.secciones))return false;
 const sections=data.secciones;
 return changes.every(change=>{const s=sections.find((x:unknown)=>x&&typeof x==='object'&&'codigo' in x&&x.codigo===change.codigo);
  return !!s&&s.activo!==false&&s.visible!==false&&change.textos.every(t=>(typeof s[t.campo]==='string'?s[t.campo].trim():'')===t.nuevo.trim());
 })&&imageCodes.every(code=>{const next=fondoPublico(data,code);return !!next&&next!==fondoPublico(previous,code)});
}
