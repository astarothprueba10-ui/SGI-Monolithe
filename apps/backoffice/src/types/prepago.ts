export type EstadoAtencion = 'RECIBIDA' | 'EN_REVISION' | 'REQUIERE_INFORMACION' | 'ATENDIDA' | 'CANCELADA';
export type EstadoRevision = Exclude<EstadoAtencion, 'RECIBIDA'>;
export type ModalidadPrepago = 'REDUCIR_PLAZO' | 'REDUCIR_CUOTA' | 'LIQUIDACION_TOTAL';

export interface AtencionPrepago {
  idSolicitud: string; idVenta: number; idPlan: number; codigoVenta: string;
  modalidad: ModalidadPrepago; montoReferencial: number | null;
  estado: EstadoAtencion; versionRevision: number; mensajeFinanzas: string | null;
  creadoEn: string; actualizadoEn: string; requiereVerificacionContractual: boolean; planVigente: boolean;
}
export interface BandejaPrepago { items: AtencionPrepago[]; limite: number }
export interface DiagnosticoPlan {
  id_plan_pago: number; id_venta: number; codigo_venta: string; numero_version: number;
  tasa_interes_pct: number | null; tiene_snapshot: boolean; contrato_firmado: boolean;
  evidencia_firma: boolean; parciales: number; exigibles: number; adelantadas: number;
  pagos_por_conciliar: boolean; requiereRevisionContractual: boolean;
}
export interface DiagnosticoPrepago { items: DiagnosticoPlan[]; total: number; advertencia: string }
export interface VersionPrepago {
  idPlan: number; version: number; vigente: boolean; estado: string; capitalContractual: number;
  capitalApertura: number; interesPlan: number | null; totalPlan: number | null;
  fechaCierre: string | null; motivoCierre: string | null;
}
export interface CuotaPrepago {
  idCuota: number; numero: number; vencimiento: string; capital: number; interes: number;
  importe: number; estadoRegistrado: string; abonadoConfirmado: number; saldoExigible: number;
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
 cuotas:Array<{idCuota:number;numero:number;fechaVencimiento:string;capital:number;interes:number;montoCuota:number;abonadoConfirmado:number;saldoCuota:number;estadoCalculado:'PAGADA'|'LIQUIDADA';estadoRegistrado:string}>;
}
export interface ResumenPrepago {
 cierreLiquidacion?:CierreLiquidacion|null;
 plazoOriginal?:number|null; operacionesExtraordinarias?:OperacionExtraordinaria[]; reservaConfirmada?:number;
  idVenta: number; idPlan: number; version: number; capitalContractual: number; capitalApertura: number;
  capitalPendiente: number | null; interesesPendientes: number | null; saldoExigible: number;
  inicialPorConciliar: number; pagosConfirmadosSinAplicar: number; capitalExtraordinarioConfirmado: number;
  interesDevengadoConfirmado: number; ahorroIntereses: number; versiones: VersionPrepago[]; cuotas: CuotaPrepago[];
}
export interface RegularizacionPrepago {
  idVenta: number; idPlan: number; version: number; motivos: string[];
  diferenciaCapital: number | null; diferenciaInteres: number | null; diferenciaTotal: number | null;
  cuotasParciales: number; cuotasExigiblesAlCorte: number; cuotasAdelantadas: number;
  capitalCuotasAdelantadas?: number; interesCuotasAdelantadas?: number;
  documentosFirmados?: {idArchivo:number;nombre:string}[];
  verificacionHistorica?: {tipoTasaContractual:string;tasaNominalAnualPct:number;idVerificacion:number}|null;
}
export const estadosAtencion: Record<EstadoAtencion,string> = {
  RECIBIDA:'Recibida', EN_REVISION:'En revisión', REQUIERE_INFORMACION:'Requiere información',
  ATENDIDA:'Atendida', CANCELADA:'Cancelada'
};
export const modalidadesPrepago: Record<ModalidadPrepago,string> = {
  REDUCIR_PLAZO:'Reducir plazo', REDUCIR_CUOTA:'Reducir cuota', LIQUIDACION_TOTAL:'Liquidación total'
};
export function transicionesAtencion(estado: EstadoAtencion): EstadoRevision[] {
  if (estado==='RECIBIDA' || estado==='REQUIERE_INFORMACION') return ['EN_REVISION','CANCELADA'];
  if (estado==='EN_REVISION') return ['REQUIERE_INFORMACION','ATENDIDA','CANCELADA'];
  return [];
}
export function revisionValida(estado: EstadoRevision, mensaje: string): boolean {
  return mensaje.trim().length<=500 && (estado==='EN_REVISION' || mensaje.trim().length>0);
}
export function filtrarAtenciones(items: AtencionPrepago[], texto: string, estado: string): AtencionPrepago[] {
  const q=texto.trim().toLocaleLowerCase('es-PE');
  return items.filter(a=>(estado==='TODOS'||a.estado===estado)&&
    [a.codigoVenta,String(a.idVenta),modalidadesPrepago[a.modalidad],a.idSolicitud].some(v=>v.toLocaleLowerCase('es-PE').includes(q)));
}
export function indicadoresAtencion(items: AtencionPrepago[]) {
  return {total:items.length,recibidas:items.filter(a=>a.estado==='RECIBIDA').length,
    revision:items.filter(a=>a.estado==='EN_REVISION').length,
    informacion:items.filter(a=>a.estado==='REQUIERE_INFORMACION').length};
}
export const importePrepago=(n:number|null|undefined)=>n==null?'—':new Intl.NumberFormat('es-PE',{minimumFractionDigits:2,maximumFractionDigits:2}).format(n);

export interface CuotaProyectada { numero:number; vencimiento:string; capital:number; interes:number; importe:number }
export interface ProyeccionPrepago {
 idVenta:number; idPlan:number; version:number; moneda:string; modalidad:ModalidadPrepago; fechaCorte:string;
 capitalAntes:number; capitalExtraordinario:number; capitalDespues:number; interesDevengado:number;
 montoReferencialDeposito:number; cuotaReferencia:number; cuotaOriginalReferencia:number;
 interesFuturoOriginal:number; interesFuturoNuevo:number; interesDevengadoCondonado?:number; ahorroTotalIntereses?:number; politicaLiquidacion?:'SOLO_CAPITAL_V1';
 ahorroEstimado:number; totalFuturo:number;
 cantidadCuotas:number; cantidadCuotasOriginales:number; cuotas:CuotaProyectada[]; cuotasOriginales:CuotaProyectada[];
 vinculante:false; advertencia:string;
}
export interface HistorialAtenciones { items:AtencionPrepago[]; total:number; pagina:number; tamano:number }
export function abonoValido(modalidad:ModalidadPrepago,monto:string):boolean {
 return modalidad==='LIQUIDACION_TOTAL'||(/^\d{1,12}(\.\d{1,2})?$/.test(monto.trim())&&Number(monto)>0);
}

export type EstadoOperacionPrepago='RECIBIDA'|'OBSERVADA'|'RECHAZADA'|'VERIFICADA'|'APLICADA'|'RECTIFICADA';
export interface OperacionPrepago {
 idSolicitud:string; idCarga:string; codigoVenta:string; codigoSolicitud?:string; codigoPago?:string|null; proyecto?:string; lote?:string; cliente?:string|null; metodo?:string; idCuentaDeclarada?:number|null; cuentaReceptora?:string|null; modalidad:ModalidadPrepago; estado:EstadoOperacionPrepago;
 fechaDeclarada:string; fechaVerificada:string|null; fechaRecepcion:string; montoDeclarado:number; montoVerificado:number|null;
 montoCotizado:number; capitalAntes:number; capitalExtraordinario:number; capitalDespues:number|null;
 interesDevengado:number; ahorroEstimado:number|null; versionEvidencia:number; versionPlan:number;
 codigoMetodo:string; nombreArchivo:string; numeroOperacion:string; mensaje:string|null; planVigente:boolean;
 ingresoAplicado:number|null; idPago:number|null;
}
export interface BandejaOperacionesPrepago {
 items:OperacionPrepago[]; total:number; limite:number; flujoHabilitado?:boolean;
 indicadores:{pendientes:number;observadas:number;verificadas:number;aplicadas:number;rechazadas:number;rectificadas:number};
}
export const estadosOperacionPrepago:Record<EstadoOperacionPrepago,string>={
 RECIBIDA:'Pendiente de revisión',OBSERVADA:'Observada',RECHAZADA:'Rechazada',
 VERIFICADA:'Verificada, pendiente de aplicación',APLICADA:'Aplicada',RECTIFICADA:'Rectificada'
};
export function filtrarOperacionesPrepago(items:OperacionPrepago[],texto:string,estado:string) {
 const q=texto.trim().toLocaleLowerCase('es-PE');
 return items.filter(a=>(estado==='TODOS'||a.estado===estado)&&
  [a.codigoVenta,a.codigoSolicitud,a.codigoPago,a.idSolicitud,a.proyecto,a.lote,a.cliente,a.metodo,a.cuentaReceptora,modalidadesPrepago[a.modalidad]].some(v=>v?.toLocaleLowerCase('es-PE').includes(q)));
}
