import {cmsApi} from '../lib/apiClient';
import type {SeccionCmsPreview} from './cmsPreview';
import type {BorradorCms} from './webContentDraftService';
export type EditorialSnapshot={id:number;sections:SeccionCmsPreview[];drafts:BorradorCms[];revision:number;fecha:string|null};
let pending:Promise<EditorialSnapshot>|null=null;
export function loadEditorialSnapshot(){
 if(pending)return pending;
 const request=cmsApi.get<EditorialSnapshot>('/cms/editorial/inicio',{cache:'no-store'}).then(d=>{
  if(!Number.isSafeInteger(d.id)||d.id<1||!Number.isSafeInteger(d.revision)||d.revision<0||!Array.isArray(d.sections)||!Array.isArray(d.drafts))throw Error('Respuesta editorial inválida');
  return d;
 });
 pending=request;
 void request.finally(()=>{if(pending===request)pending=null}).catch(()=>{});
 return request;
}
export async function readPublicEditorial():Promise<unknown>{
 const base=(import.meta.env.VITE_CMS_API_URL??'http://localhost:8082/api').replace(/\/+$/,'');
 const response=await fetch(base+'/public/paginas/editorial/inicio',{cache:'no-store',credentials:'omit',headers:{Accept:'application/json'}});
 if(!response.ok)throw Error('No se pudo verificar el contenido público (HTTP '+response.status+').');
 const result:unknown=await response.json();
 if(!result||typeof result!=='object'||!('codigo' in result)||result.codigo!=='INICIO')throw Error('La respuesta pública no corresponde a Inicio.');
 return result;
}
