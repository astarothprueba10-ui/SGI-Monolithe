import { coreApi } from '../lib/apiClient';

export type CommercialAction='MATRIZ'|'TARIFA'|'DISPONIBILIDAD'|'IMPORTACION'|'PUBLICACION'|'ETAPAS'|'ASESOR_POLITICA'|'ASESOR_LABORAL'|'ASESOR_ALTA'|'ASESOR_TASAS'|'ASESOR_APROBAR'|'ASESOR_REGULARIZAR'|'ASESOR_ACTIVAR'|'ASESOR_RECUPERAR'|'ASESOR_JORNADA'|'ASESOR_ASISTENCIA'|'ASESOR_JUSTIFICAR'|'ASESOR_BONO'|'ASESOR_BONO_ANULAR'|'ASESOR_LIQ_REVISAR'|'ASESOR_LIQ_APROBAR'|'ASESOR_LIQ_ANULAR'|'ASESOR_FIN_REGISTRAR'|'ASESOR_FIN_CONFIRMAR'|'ASESOR_FIN_RECHAZAR'|'ASESOR_FIN_CUENTA'|'ASESOR_SEDE'|'ASESOR_RETENCION'|'ASESOR_RETENCION_CONFIGURAR'|'ASESOR_INCIDENCIA_POLITICA'|'ASESOR_INCIDENCIA_DECIDIR';
export interface CommercialChallenge {challengeId:string;correo:string;proyectoNombre:string;expiraEn:number;reenviarEn:number}
export interface CommercialPrompt {project:number;action:CommercialAction;body:Record<string,unknown>;resolve:(token:string)=>void;reject:(error:Error)=>void}
let listener:((prompt:CommercialPrompt)=>void)|null=null;
let pending=false;
export function registerCommercialPrompt(fn:(prompt:CommercialPrompt)=>void) {
 listener=fn;
 return ()=>{if(listener===fn)listener=null;};
}
export const commercialMfaService={
 iniciar:async(p:CommercialPrompt)=>{
  const inicio=performance.now();
  try{return await coreApi.post<CommercialChallenge>(p.project===0?'/crm/asesores-fundamentos/mfa/iniciar':`/proyectos/${p.project}/mfa-comercial/iniciar`,{accion:p.action,datos:p.body});}
  finally{console.info('[MFA comercial]',p.action,'solicitudMs:',Math.round(performance.now()-inicio));}
 },
 verificar:(project:number,challengeId:string,codigo:string)=>coreApi.post<{approvalToken:string}>(project===0?'/crm/asesores-fundamentos/mfa/verificar':`/proyectos/${project}/mfa-comercial/verificar`,{challengeId,codigo})
};
export async function commercialMutation<T>(project:number,action:CommercialAction,path:string,method:'POST'|'PUT',body:Record<string,unknown>):Promise<T>{
 if(!listener||pending)throw new Error('No se puede iniciar otra confirmación comercial en este momento.');
 const snapshot=JSON.parse(JSON.stringify(body)) as Record<string,unknown>;
 pending=true;
 try{
  const token=await new Promise<string>((resolve,reject)=>listener!({project,action,body:snapshot,resolve,reject}));
  const options={headers:{'X-Commercial-Approval':token}};
  const inicio=performance.now();
  try{return await (method==='POST'?coreApi.post<T>(path,snapshot,options):coreApi.put<T>(path,snapshot,options));}
  finally{console.info('[Operacion comercial]',action,'registroHttpMs:',Math.round(performance.now()-inicio));}
 }finally{pending=false;}
}
