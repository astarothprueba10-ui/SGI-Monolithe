/** 5.4.4: lecturas y escrituras del Portal Cliente, exclusivamente por Core JWT. */
export type DestinoVoucher = 'CUOTA' | 'INICIAL';
export type EstadoVoucher = 'PENDIENTE' | 'APROBADO' | 'RECHAZADO';

export interface PortalOpcionCuota {
  idCuota: number;
  numero: number;
  fechaVencimiento: string;
  saldo: number;
  enRevision?: boolean;
}
export interface PortalOpcionOperacion {
  idVenta: number;
  codigoVenta: string;
  proyecto: string;
  manzana: string | null;
  numeroLote: string;
  planActivo: boolean;
  idPlan?: number | null;
  saldoInicial: number;
  cuotas: PortalOpcionCuota[];
}
export interface PortalMetodoPago {
  idMetodoPago: number;
  nombre: string;
  codigo: string;
}
export interface PortalVoucher {
  subsanado?:boolean; observacionPendiente?:boolean; motivoObservacion?:string|null; idObservacion?:string|null;
  idCuentaDeclarada?:number|null; idMetodoPago?:number; codigoMetodo?:string;
  idVoucher: number;
  codigoVoucher: string;
  idVenta: number;
  codigoVenta: string;
  destino: DestinoVoucher | 'PREPAGO';
  idPlan?: number | null;
  idCuota?: number | null;
  estadoPrepago?: 'APLICADA' | 'REVERTIDA' | null;
  numeroCuota: number | null;
  monto: number;
  metodoPago: string;
  cuentaDeclarada?: string|null;
  fechaOperacion: string;
  fechaRegistro: string;
  fechaRevision: string | null;
  estadoVoucher: EstadoVoucher;
  estadoPago: string;
  montoAplicado: number;
  numeroOperacion: string | null;
  nombreArchivo: string;
  motivoRechazo: string | null;
}
export interface PortalAmortizacionHistorial {
 idSolicitud:string; idCarga:string; idVenta:number; codigoVenta:string; codigoSolicitud:string; codigoPago:string|null; idVoucher:number|null;
 modalidad:'REDUCIR_CUOTA'|'REDUCIR_PLAZO'|'LIQUIDACION_TOTAL';
 estado:'RECIBIDA'|'OBSERVADA'|'RECHAZADA'|'VERIFICADA'|'APLICADA'|'RECTIFICADA';
 monto:number; fechaRegistro:string; fechaOperacion:string; metodo:string; cuenta:string|null; numeroOperacion:string; nombreArchivo:string; mensaje:string|null;
 capitalAntes:number; capitalDespues:number; cuotaReferencia:number; cantidadCuotas:number; ahorro:number;
}
export interface PortalVouchersResponse {
  amortizaciones?: PortalAmortizacionHistorial[];
  operaciones: PortalOpcionOperacion[];
  metodos: PortalMetodoPago[];
  comprobantes: PortalVoucher[];
  cuentas?: PortalCuentaReceptora[];
  total: number;
  moneda: 'PEN';
  advertencia: string;
}
export interface PortalPrepararVoucherInput {
  idVenta: number;
  destino: DestinoVoucher;
  idCuota: number | null;
  monto: number;
  idMetodoPago: number;
  idCuenta: number;
  tipoPago?: 'CUOTA'|'ADELANTO'|'INICIAL';
  fechaOperacion: string;
  numeroOperacion: string | null;
  nombreArchivo: string;
  tipoMime: string;
  tamanioBytes: number;
}
export interface PortalCargaVoucher {
  idCarga: string;
  bucket: 'vouchers-ventas-private';
  claveArchivo: string;
  urlCarga: string;
  tipoMime: string;
  maxBytes: number;
  expiresInSeconds: number;
}
export interface PortalRegistroVoucher {
  idPago: number;
  idVoucher: number;
  destino: DestinoVoucher;
  estadoPago: string;
  estadoVoucher: EstadoVoucher;
  reutilizado: boolean;
  saldoAplicado: number;
}

export interface PortalCuentaReceptora { esEnsayo?:boolean; idCuenta:number; nombre:string; entidad:string; titular:string|null; tipo:'BANCO'|'BILLETERA_DIGITAL'|'CAJA'; numero:string|null; cci:string|null; moneda:string; metodos:number[]; }

export interface ResumenPagoRecibido {idVenta:number;codigoVenta:string;concepto:string;lote:string;monto:number;medio:string;cuenta:string;fecha:string;idVoucher:number;estado:EstadoVoucher;ensayo:boolean;}
