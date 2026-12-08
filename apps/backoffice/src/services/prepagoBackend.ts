import { coreApi } from '../lib/apiClient';
import type { BandejaOperacionesPrepago, ProyeccionPrepago, HistorialAtenciones, ModalidadPrepago, AtencionPrepago, BandejaPrepago, DiagnosticoPrepago, EstadoRevision, RegularizacionPrepago, ResumenPrepago } from '../types/prepago';

const ruta='/finanzas/prepagos';
export const prepagoBackend={
  proyectar:(idVenta:number,modalidad:ModalidadPrepago,abonoCapital:number|null,signal?:AbortSignal)=>coreApi.post<ProyeccionPrepago>('/backoffice/prepagos/proyectar',{idVenta,modalidad,abonoCapital},{signal,cache:'no-store'}),
  historial:(pagina:number,busqueda:string,signal?:AbortSignal)=>coreApi.get<HistorialAtenciones>(ruta+'/historial?'+new URLSearchParams({pagina:String(pagina),tamano:'20',busqueda}),{signal,cache:'no-store'}),
  operaciones:(signal?:AbortSignal)=>coreApi.get<BandejaOperacionesPrepago>(ruta+'/operaciones',{signal,cache:'no-store'}),
  archivoOperacion:(id:string)=>coreApi.get<{url:string;nombreArchivo:string;expiresInSeconds:number}>(ruta+'/flujo/'+encodeURIComponent(id)+'/archivo',{cache:'no-store'}),
  revisarOperacion:(datos:Record<string,unknown>)=>coreApi.post<Record<string,unknown>>(ruta+'/flujo/revisar',datos),
  atenciones: (signal?:AbortSignal)=>coreApi.get<BandejaPrepago>(ruta+'/atenciones',{signal,cache:'no-store'}),
  revisar: (id:string,versionRevision:number,estado:EstadoRevision,mensaje:string)=>coreApi.patch<AtencionPrepago>(
    ruta+'/atenciones/'+encodeURIComponent(id),{versionRevision,estado,mensaje:mensaje.trim()||null}),
  diagnostico: (signal?:AbortSignal)=>coreApi.get<DiagnosticoPrepago>(ruta+'/diagnostico',{signal,cache:'no-store'}),
  regularizacion: (id:number,signal?:AbortSignal)=>coreApi.get<RegularizacionPrepago>(ruta+'/ventas/'+id+'/regularizacion',{signal,cache:'no-store'}),
  verificarHistorico:(id:number,datos:{idArchivo:number;tipoTasa:'TNA'|'TEA';tasaAnualPct:number;motivo:string})=>coreApi.post<{verificado:boolean}>(ruta+'/ventas/'+id+'/verificar-condiciones',datos),
  resumen: (id:number,signal?:AbortSignal)=>coreApi.get<ResumenPrepago>(ruta+'/ventas/'+id+'/resumen',{signal,cache:'no-store'})
};
