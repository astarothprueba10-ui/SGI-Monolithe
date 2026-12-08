import type {PortalCuotaReal} from './portal-cronograma';
export type ModalidadPrepago='REDUCIR_PLAZO'|'REDUCIR_CUOTA'|'LIQUIDACION_TOTAL';
export type EstadoAtencion='RECIBIDA'|'EN_REVISION'|'REQUIERE_INFORMACION'|'ATENDIDA'|'CANCELADA';
export interface CuotaProyectada {
 numero:number; vencimiento:string; capital:number; interes:number; importe:number; saldo:number;
}
export interface ProyeccionPrepago {
 idVenta:number; idPlan:number; version:number; moneda:'PEN'; modalidad:ModalidadPrepago; fechaCorte:string;
 capitalAntes:number; capitalExtraordinario:number; capitalDespues:number; interesDevengado:number;
 montoReferencialDeposito:number; cuotaReferencia:number; interesFuturoOriginal:number; interesFuturoNuevo:number;
 interesDevengadoCondonado?:number; ahorroTotalIntereses?:number; politicaLiquidacion?:'SOLO_CAPITAL_V1';
 ahorroEstimado:number; cantidadCuotas:number; totalFuturo:number; cuotas:CuotaProyectada[];
 vinculante:false; advertencia:string; soloEstimacion?:boolean; cuotasSupuestas?:number[]; cuotasAnticipadas?:number[]; fechaPeriodoCubierto?:string;
}
export interface AtencionPrepago {
 idSolicitud:string; idVenta:number; idPlan:number; modalidad:ModalidadPrepago; montoReferencial:number|null;
 estado:EstadoAtencion; versionRevision:number; mensajeFinanzas:string|null; creadoEn:string; actualizadoEn:string;
 vinculante:false; pagoRegistrado:false;
}
export interface AtencionesPrepago {items:AtencionPrepago[];limite:number}
export interface SolicitudAtencion {idSolicitud:string;idVenta:number;modalidad:ModalidadPrepago;montoReferencial:number|null}
export interface VersionPrepago {
 idPlan:number;version:number;vigente:boolean;estado:string;capitalContractual:number;
 capitalApertura:number;interesPlan:number;totalPlan:number;fechaCierre:string|null;motivoCierre:string|null;
 fechaAplicacion?:string|null; cuotas?:Array<{numero:number;vencimiento:string;capital:number;interes:number;importe:number;estadoRegistrado:string;abonadoConfirmado:number}>;
}
export interface OperacionExtraordinaria {
 codigoPago:string; modalidad:ModalidadPrepago; fecha:string; capital:number; interes:number; importe:number;
}
export interface CierreLiquidacion {
 plazoOriginal?:number|null; capitalOriginal?:number; inicialConfirmada?:number; reservaConfirmada?:number;
 totalPropiedad?:number; operacionesExtraordinarias?:OperacionExtraordinaria[]; trazabilidadCompleta?:boolean;
 cantidadCuotas:number; cuotasPagadas:number; cuotasLiquidadas:number;
 aplicadoCuotas:number; amortizacionConfirmada:number; liquidacionConfirmada:number;
 codigoPagoLiquidacion:string; interesesPagados:number; totalFinanciamiento:number; ahorroIntereses:number;
 cuotas:PortalCuotaReal[];
}
export interface ResumenPrepago {
 cierreLiquidacion?:CierreLiquidacion|null;
 plazoOriginal?:number|null; operacionesExtraordinarias?:OperacionExtraordinaria[]; reservaConfirmada?:number;
 idVenta:number;idPlan:number;version:number;estadoPlan:string;capitalContractual:number;capitalApertura:number;
 capitalPendiente:number|null;interesesPendientes:number|null;saldoExigible:number;saldoVencido:number;
 inicialPorConciliar:number;pagosConfirmadosSinAplicar:number;capitalExtraordinarioConfirmado:number;
 interesDevengadoConfirmado:number;ahorroIntereses:number;versiones:VersionPrepago[];
}
