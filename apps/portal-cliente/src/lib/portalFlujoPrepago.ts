import {portalCoreGet,portalCorePost} from './portalCoreApi';
import type {ModalidadPrepago,ProyeccionPrepago} from '../types/portal-prepago';
import type {PortalCargaVoucher,PortalMetodoPago} from '../types/portal-vouchers';
export interface EvidenciaPrepago {
 idCarga:string; estado:'PREPARADA'|'RECIBIDA'|'OBSERVADA'|'RECHAZADA'|'VERIFICADA'|'EXPIRADA';
 idMetodoPago:number; idCuenta?:number|null; fechaRecepcion?:string|null; fechaDeclarada:string; montoDeclarado:number; nombreArchivo:string; numeroOperacion:string; expiraEn:string; mensaje:string|null;
}
export interface CotizacionPrepago {
 idSolicitud:string; codigoSolicitud?:string; idVenta:number; idPlan:number; modalidad:ModalidadPrepago; fechaCorte:string; montoCotizado:number;
 estado:'SIMULADA'|'CONFORME'|'EN_REVISION'|'OBSERVADA'|'RECHAZADA'|'APLICADA'|'REVERTIDA'|'EXPIRADA';
 vigenteHoy:boolean; idVoucher?:number|null; idPago?:number|null; simulacion:ProyeccionPrepago; evidencia:EvidenciaPrepago|null; aplicada:boolean; rectificada:boolean;
}
export interface EstadoFlujoPrepago {habilitado:boolean;motivoBloqueo?:string|null;items:CotizacionPrepago[];metodos:PortalMetodoPago[]}
const base='/portal-cliente/prepagos/flujo';
export const portalFlujoPrepago={
 estado:(idVenta:number,signal?:AbortSignal)=>portalCoreGet<EstadoFlujoPrepago>(base+'/'+idVenta,signal),
 cotizar:(idSolicitud:string,r:ProyeccionPrepago,cantidad:number|null)=>portalCorePost<CotizacionPrepago>(base+'/cotizar',{
  idSolicitud,idVenta:r.idVenta,idPlan:r.idPlan,modalidad:r.modalidad,cantidad,monto:r.montoReferencialDeposito,fechaCorte:r.fechaCorte}),
 conformar:(q:CotizacionPrepago)=>portalCorePost<CotizacionPrepago>(base+'/conformar',{idSolicitud:q.idSolicitud,monto:q.montoCotizado}),
 cancelar:(idSolicitud:string)=>portalCorePost<{estado:string}>(base+'/cancelar',{idSolicitud}),
 preparar:(datos:Record<string,unknown>)=>portalCorePost<PortalCargaVoucher>(base+'/preparar',datos),
 registrar:(idCarga:string)=>portalCorePost<{estado:string}>(base+'/registrar',{idCarga})
};
