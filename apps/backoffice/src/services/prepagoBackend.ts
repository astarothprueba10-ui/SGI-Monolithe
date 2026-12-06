import { coreApi } from '../lib/apiClient';
import type { AtencionPrepago, BandejaPrepago, DiagnosticoPrepago, EstadoRevision, RegularizacionPrepago, ResumenPrepago } from '../types/prepago';

const ruta='/finanzas/prepagos';
export const prepagoBackend={
  atenciones: (signal?:AbortSignal)=>coreApi.get<BandejaPrepago>(ruta+'/atenciones',{signal,cache:'no-store'}),
  revisar: (id:string,versionRevision:number,estado:EstadoRevision,mensaje:string)=>coreApi.patch<AtencionPrepago>(
    ruta+'/atenciones/'+encodeURIComponent(id),{versionRevision,estado,mensaje:mensaje.trim()||null}),
  diagnostico: (signal?:AbortSignal)=>coreApi.get<DiagnosticoPrepago>(ruta+'/diagnostico',{signal,cache:'no-store'}),
  regularizacion: (id:number,signal?:AbortSignal)=>coreApi.get<RegularizacionPrepago>(ruta+'/ventas/'+id+'/regularizacion',{signal,cache:'no-store'}),
  resumen: (id:number,signal?:AbortSignal)=>coreApi.get<ResumenPrepago>(ruta+'/ventas/'+id+'/resumen',{signal,cache:'no-store'})
};
