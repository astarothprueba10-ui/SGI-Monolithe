import { coreApi } from '../lib/apiClient';
import type { BandejaOperacionesPrepago, ProyeccionPrepago, HistorialAtenciones, ModalidadPrepago, AtencionPrepago, BandejaPrepago, DiagnosticoPrepago, EstadoRevision, RegularizacionPrepago, ResumenPrepago } from '../types/prepago';

const ruta='/finanzas/prepagos';
export const prepagoBackend={
  proyectar:(idVenta:number,modalidad:ModalidadPrepago,abonoCapital:number|null,signal?:AbortSignal)=>coreApi.post<ProyeccionPrepago>('/backoffice/prepagos/proyectar',{idVenta,modalidad,abonoCapital},{signal,cache:'no-store'}),
  historial:(pagina:number,busqueda:string,signal?:AbortSignal)=>coreApi.get<HistorialAtenciones>(ruta+'/historial?'+new URLSearchParams({pagina:String(pagina),tamano:'20',busqueda}),{signal,cache:'no-store'}),
  operaciones:(signal?:AbortSignal)=>coreApi.get<BandejaOperacionesPrepago>(ruta+'/operaciones',{signal,cache:'no-store'}),
  atenciones: (signal?:AbortSignal)=>coreApi.get<BandejaPrepago>(ruta+'/atenciones',{signal,cache:'no-store'}),
  revisar: (id:string,versionRevision:number,estado:EstadoRevision,mensaje:string)=>coreApi.patch<AtencionPrepago>(
    ruta+'/atenciones/'+encodeURIComponent(id),{versionRevision,estado,mensaje:mensaje.trim()||null}),
  diagnostico: (signal?:AbortSignal)=>coreApi.get<DiagnosticoPrepago>(ruta+'/diagnostico',{signal,cache:'no-store'}),
  regularizacion: (id:number,signal?:AbortSignal)=>coreApi.get<RegularizacionPrepago>(ruta+'/ventas/'+id+'/regularizacion',{signal,cache:'no-store'}),
  resumen: (id:number,signal?:AbortSignal)=>coreApi.get<ResumenPrepago>(ruta+'/ventas/'+id+'/resumen',{signal,cache:'no-store'})
};
