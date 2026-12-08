import {portalCoreGet,portalCorePost} from './portalCoreApi';
import type {AtencionesPrepago,AtencionPrepago,ModalidadPrepago,ProyeccionPrepago,SolicitudAtencion} from '../types/portal-prepago';
const base='/portal-cliente/prepagos';
export const portalPrepago={
 proyectar:(idVenta:number,modalidad:ModalidadPrepago,abonoCapital:number|null,signal?:AbortSignal)=>
  portalCorePost<ProyeccionPrepago>(base+'/proyectar-fecha',{idVenta,modalidad,abonoCapital},signal),
 atenciones:(signal?:AbortSignal)=>portalCoreGet<AtencionesPrepago>(base+'/atenciones',signal),
 solicitar:(s:SolicitudAtencion)=>portalCorePost<AtencionPrepago>(base+'/atenciones',{...s})
};
