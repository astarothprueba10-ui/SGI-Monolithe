import type {CrmSituacionComercial,CrmProspect} from '../services/crmBackend';
export function etiquetasOperaciones(s?:CrmSituacionComercial):string[]{
 if(!s)return [];
 const etiqueta=(n:number,singular:string,plural:string)=>n===1?singular:n+' '+plural;
 return [
  s.ventasFinanzas>0?etiqueta(s.ventasFinanzas,'Venta pendiente de Finanzas','ventas pendientes de Finanzas'):'',
  s.ventasContrato>0?etiqueta(s.ventasContrato,'Venta pendiente de contrato','ventas pendientes de contrato'):'',
  s.separacionesVigentes>0?etiqueta(s.separacionesVigentes,'Separación vigente','separaciones vigentes'):'',
  s.separacionesPendientes>0?etiqueta(s.separacionesPendientes,'Separación por validar','separaciones por validar'):''
 ].filter(Boolean);
}
export function etiquetaComprador(p:CrmProspect):string {
 const cliente=p.estado_codigo==='CONVERTIDO'||p.categoria==='COMPRADOR';
 const operaciones=etiquetasOperaciones(p.situacionComercial);
 const estado=cliente?'Cliente':operaciones.length?'Potencial':p.estado_codigo==='CON_RESERVA'?'Con separación':p.estado_nombre;
 return [estado,...operaciones].join(' · ');
}

/** Una línea por comprador; las descripciones completas permanecen en el título accesible. */
export function resumenOperaciones(s?:CrmSituacionComercial):{texto:string;detalle:string}|null {
 if(!s)return null;
 const partes=[
  s.ventasFinanzas>0?'Finanzas ('+s.ventasFinanzas+')':'',
  s.ventasContrato>0?'Contrato ('+s.ventasContrato+')':'',
  s.separacionesVigentes>0?'Separación ('+s.separacionesVigentes+')':'',
  s.separacionesPendientes>0?'Por validar ('+s.separacionesPendientes+')':''
 ].filter(Boolean);
 if(!partes.length)return null;
 return {texto:partes.join(' · '),detalle:etiquetasOperaciones(s).join(' · ')};
}
