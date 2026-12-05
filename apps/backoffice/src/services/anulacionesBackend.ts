import { coreApi } from '../lib/apiClient';
import { supabase } from '../lib/supabase';

export type TipoOperacion = 'VENTA' | 'SEPARACION';
export type EstadoSolicitud =
  | 'SOLICITADA' | 'EN_REVISION' | 'PENDIENTE_FINANZAS' | 'PENDIENTE_LEGAL'
  | 'APROBADA' | 'RECHAZADA' | 'EJECUTADA' | 'CANCELADA';
export type ResultadoRevision = 'CONFORME' | 'OBSERVADA' | 'NO_PROCEDE';
export type AccionGerencia =
  'INICIAR_REVISION' | 'DERIVAR_FINANZAS' | 'DERIVAR_LEGAL' | 'APROBAR' | 'RECHAZAR' | 'EJECUTAR';
export type CategoriaMotivo =
  'DESISTIMIENTO_CLIENTE' | 'MUTUO_ACUERDO' | 'ERROR_COMERCIAL' | 'INCUMPLIMIENTO' | 'OTRO' | 'PLAZO_VENCIDO' | 'MORA_TRES_CUOTAS';
export type TipoDocumentoLegal =
  'INFORME_LEGAL' | 'ACUERDO_RESOLUCION' | 'CARTA_NOTARIAL' | 'OTRO_SUSTENTO' | 'SUSTENTO_CIERRE' | 'COMPROBANTE_DEVOLUCION';

export interface IndicadoresAnulacion { abiertas:number; finanzas:number; legal:number; ejecutadas:number }
export interface ResumenFinancieroAnulacion {
 pagosHistoricos:number; vouchersHistoricos:number; pagosNoAnulados:number; vouchersNoRechazados:number;
 planesAbiertos:number; cuotasNoAnuladas:number; planesHistoricos:number; cuotasHistoricas:number;
 declaracionesPendientes:number; comprobantesVenta:number; importeDeclarado:number; creditoDistribuido:number;
 desglosesPendientes:number; importeConfirmado:number; importeConciliado:number; importeEnRevision:number; moneda:string|null;
}
export interface PropuestaLiquidacionAnulacion { recibido:number; devolucion:number; retencion:number; moneda:string; sustento:string; fecha:string; estado:'PROPUESTA'; vigente:boolean }
export type AccionRegularizacion='LEGAL'|'AUTORIZAR'|'LIQUIDAR'|'CERRAR'|'REABRIR';
export type MecanismoResolucion='MUTUO_DISENSO'|'RESOLUCION_JUDICIAL'|'REQUERIMIENTO_NOTARIAL'|'CLAUSULA_RESOLUTORIA'|'CANCELACION_COMERCIAL'|'CADUCIDAD_SEPARACION';
export interface RegularizacionAnulacion {legal:boolean;autorizada:boolean;liquidada:boolean;cerrada:boolean;mecanismo:MecanismoResolucion;liberarLote:boolean;fechaLegal:string|null;fechaAutorizacion:string|null;fechaLiquidacion:string|null;fechaCierre:string|null;codigoEgreso:string|null;vigente:boolean}
export interface CuentaEgresoAnulacion {idCuenta:number;nombre:string;moneda:string;terminaEn:string}
export interface FinalizarAnulacionInput {versionEsperada:number;sustento:string;idEvidenciaCierre?:number|null;idEvidenciaPago?:number|null;idCuenta?:number|null;fecha?:string|null;referencia?:string|null;mecanismo?:MecanismoResolucion|null;liberarLote:boolean;confirmarEgreso:boolean}
export interface RegularizacionInput {versionEsperada:number;accion:AccionRegularizacion;sustento:string;idEvidencia?:number|null;idCuenta?:number|null;fecha?:string|null;referencia?:string|null;mecanismo?:MecanismoResolucion|null;liberarLote?:boolean}
export interface MoraAnulacion { cuotas:number[]; saldo:number; fechaCorte:string }
export interface Pagina<T> {
  indicadores?:IndicadoresAnulacion;
  proyectos?:string[];
  items: T[];
  total: number;
  pagina: number;
  tamano: number;
  paginas: number;
}
export interface SolicitudAnulacion {
  idSolicitud: number;
  tipoOperacion: TipoOperacion;
  idOperacion: number;
  codigoOperacion: string;
  codigoLote: string;
  comprador?:string|null;
  proyecto?:string|null;
  origen?:'SISTEMA'|'USUARIO';
  mora?:MoraAnulacion|null;
  resumenFinanciero?:ResumenFinancieroAnulacion;
  liquidacion?:PropuestaLiquidacionAnulacion|null;
  regularizacion?:RegularizacionAnulacion|null;
  categoriaMotivo: CategoriaMotivo;
  motivo: string;
  estado: EstadoSolicitud;
  requiereRevisionFinanciera: boolean;
  requiereRevisionLegal: boolean;
  idUsuarioSolicitante: number | null;
  idUsuarioDecision: number | null;
  idUsuarioEjecucion: number | null;
  justificacionDecision: string | null;
  fechaSolicitud: string;
  fechaDecision: string | null;
  fechaEjecucion: string | null;
  version: number;
}
export interface EventoAnulacion {
  idHistorial: number;
  idSolicitud: number;
  tipoOperacion: TipoOperacion;
  idOperacion: number;
  codigoOperacion: string;
  codigoLote: string;
  evento: string;
  origen: string;
  idUsuarioActor: number | null;
  nombreUsuarioActor?: string | null;
  motivo: string | null;
  estadosAntes: Record<string, unknown> | null;
  estadosDespues: Record<string, unknown> | null;
  fechaEvento: string;
}
export interface CasoLegal {
  idSolicitud: number;
  idVenta: number;
  codigoOperacion: string;
  categoriaMotivo: string;
  motivo: string;
  estado: 'PENDIENTE_LEGAL';
  version: number;
  requiereRevisionFinanciera: boolean;
  documentosRegistrados: number;
  ultimaRevisionLegal: string | null;
  fechaSolicitud: string;
}
export interface EvidenciaLegal {
  idEvidencia: number;
  idSolicitud: number;
  tipoDocumento: TipoDocumentoLegal;
  nombreOriginal: string;
  tamanoBytes: number;
  fechaRegistro: string;
  idUsuarioRegistro: number;
  archivoDisponible: boolean;
  tipoMime?:string;
  puedeEliminar?:boolean;
  eliminacionPendiente?:boolean;
}
/** Todos los documentos se conservan; la API requiere una referencia válida por actuación. */
export function evidenciasValidas(items:EvidenciaLegal[],idSolicitud:number,tipos:TipoDocumentoLegal[],desde?:string|null):EvidenciaLegal[] {
  return items.filter(e=>e.idSolicitud===idSolicitud&&e.archivoDisponible&&!e.eliminacionPendiente&&tipos.includes(e.tipoDocumento)&&(!desde||(Number.isFinite(Date.parse(e.fechaRegistro))&&Date.parse(e.fechaRegistro)>=Date.parse(desde))))
    .sort((a,b)=>b.idEvidencia-a.idEvidencia);
}

export interface EvidenciasLegalesResponse {
  idSolicitud: number;
  estadoSolicitud: EstadoSolicitud;
  tipoOperacion: TipoOperacion;
  total: number;
  items: EvidenciaLegal[];
}
export interface ResultadoMutacion {
  success: boolean;
  idSolicitud: number;
  estadoSolicitud?: EstadoSolicitud;
  version?: number;
  mensaje?: string;
  estado?: string;
  idEvidencia?: number;
}

interface EnlaceCargaLegal {
  bucket: string;
  claveArchivo: string;
  urlCarga: string;
  tipoMime: string;
  maxBytes: number;
  expiresInSeconds: number;
}
export interface EnlaceLecturaLegal {
  idSolicitud: number;
  idEvidencia: number;
  nombreOriginal: string;
  urlLectura: string;
  expiresInSeconds: number;
}

const bucketLegal = 'anulaciones-legales-private';
const maxBytes = 10 * 1024 * 1024;
const rutaBase = '/crm/anulaciones';
const esId = (id: number) => Number.isSafeInteger(id) && id > 0;
const query = (filtros: Record<string, string | number | undefined>) => {
  const p = new URLSearchParams();
  Object.entries(filtros).forEach(([k, v]) => {
    if (v !== undefined && v !== '') p.set(k, String(v));
  });
  const t = p.toString();
  return t ? `?${t}` : '';
};

function validarUrlPrivada(raw: string, idSolicitud: number, operacion: 'upload' | 'sign'): URL {
  let url: URL;
  try { url = new URL(raw); } catch { throw new Error('Enlace privado inválido.'); }
  const configurada = import.meta.env.VITE_SUPABASE_URL;
  if (!configurada) throw new Error('Falta configurar VITE_SUPABASE_URL.');
  const origin = new URL(configurada).origin;
  const modo = operacion === 'upload' ? 'upload/sign' : 'sign';
  const prefijo = `/storage/v1/object/${modo}/${bucketLegal}/expedientes/${idSolicitud}/`;
  const uuidPdf = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpe?g|png|webp)$/;
  if (url.origin !== origin || url.username || url.password || !url.pathname.startsWith(prefijo) ||
      !uuidPdf.test(url.pathname.slice(prefijo.length)) ||
      !url.searchParams.has('token') || Array.from(url.searchParams.keys()).length !== 1 || url.hash) {
    throw new Error('El enlace no corresponde al Storage privado autorizado.');
  }
  return url;
}

export const anulacionesBackend = {
  solicitar: (body: { tipoOperacion: TipoOperacion; idOperacion: number;
    categoriaMotivo: CategoriaMotivo; motivo: string }) =>
    coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes`, body),

  listar: (params: {tipo?: string; estado?: string; busqueda?: string; pagina?: number; tamano?: number;proyecto?:string;origen?:string;categoria?:string;desde?:string;hasta?:string} = {}) =>
    coreApi.get<Pagina<SolicitudAnulacion>>(`${rutaBase}/solicitudes${query(params)}`),

  historial: (params: {tipo?: string; idOperacion?: number; pagina?: number; tamano?: number} = {}) =>
    coreApi.get<Pagina<EventoAnulacion>>(`${rutaBase}/historial${query(params)}`),

  decidir: (idSolicitud: number, body: {versionEsperada: number; accion: AccionGerencia; justificacion: string}) =>
    coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/decision`, body),

  cuentasEgreso:(idSolicitud:number)=>coreApi.get<{cuentas:CuentaEgresoAnulacion[]}>(`${rutaBase}/solicitudes/${idSolicitud}/cuentas-egreso`),
  finalizar:(idSolicitud:number,body:FinalizarAnulacionInput)=>coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/finalizar`,{...body}),
  regularizar:(idSolicitud:number,body:RegularizacionInput)=>coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/regularizacion`,{...body}),
  proponerLiquidacion: (idSolicitud:number,body:{versionEsperada:number;devolucion:number;retencion:number;sustento:string})=>coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/liquidacion`,body),

  enviarEvaluacionFinanciera: (idSolicitud:number,body:{versionEsperada:number;resultado:ResultadoRevision;devolucion:number|null;retencion:number|null;sustento:string})=>coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/evaluacion-financiera`,body),

  revisarFinanzas: (idSolicitud: number, body: {versionEsperada: number; resultado: ResultadoRevision; sustento: string}) =>
    coreApi.post<ResultadoMutacion>(`${rutaBase}/solicitudes/${idSolicitud}/revision-financiera`, body),

  listarCasosLegales: (pagina = 1, tamano = 20) =>
    coreApi.get<Pagina<CasoLegal>>(`${rutaBase}/revision-legal/pendientes${query({pagina,tamano})}`),

  revisarLegal: (idSolicitud: number, body: {versionEsperada: number; resultado: ResultadoRevision;
    sustento: string; idEvidencia: number | null}) =>
    coreApi.post<ResultadoMutacion>(`${rutaBase}/${idSolicitud}/revision-legal`, body),

  evidencias: (idSolicitud: number) =>
    coreApi.get<EvidenciasLegalesResponse>(`${rutaBase}/${idSolicitud}/evidencias-legales`),

  eliminarEvidencia: (idSolicitud:number,idEvidencia:number)=>coreApi.post<ResultadoMutacion>(`${rutaBase}/${idSolicitud}/evidencias-legales/${idEvidencia}/eliminar`),

  prepararLectura: async (idSolicitud: number, idEvidencia: number): Promise<EnlaceLecturaLegal> => {
    if (!esId(idSolicitud) || !esId(idEvidencia)) throw new Error('Expediente inválido.');
    const r = await coreApi.post<EnlaceLecturaLegal>(
      `${rutaBase}/${idSolicitud}/evidencias-legales/${idEvidencia}/preparar-lectura`);
    if (r.idSolicitud !== idSolicitud || r.idEvidencia !== idEvidencia || r.expiresInSeconds > 120) {
      throw new Error('Enlace de lectura inconsistente.');
    }
    validarUrlPrivada(r.urlLectura, idSolicitud, 'sign');
    return r;
  },

  subirEvidencia: async (idSolicitud: number, tipoDocumento: TipoDocumentoLegal, archivo: File) => {
    if (!esId(idSolicitud)) throw new Error('Solicitud inválida.');
    const extension=archivo.name.toLowerCase().split('.').pop()||'';
    const mime=({pdf:'application/pdf',jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png',webp:'image/webp'} as Record<string,string>)[extension];
    if(!mime || (archivo.type&&archivo.type!==mime) || archivo.name.length>240 || /[/\\]/.test(archivo.name) || !archivo.size || archivo.size>maxBytes){
      throw new Error('Selecciona PDF, JPG, PNG o WebP de hasta 10 MB con nombre válido.');
    }
    const carga = await coreApi.post<EnlaceCargaLegal>(
      `${rutaBase}/${idSolicitud}/evidencias-legales/preparar-carga?mime=${encodeURIComponent(mime)}`);
    const prefijo = `expedientes/${idSolicitud}/`;
    if (carga.bucket !== bucketLegal || carga.tipoMime !== mime ||
        carga.maxBytes !== maxBytes || !carga.claveArchivo.startsWith(prefijo) ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpe?g|png|webp)$/.test(carga.claveArchivo.slice(prefijo.length))) {
      throw new Error('La respuesta de carga no coincide con el expediente.');
    }
    const url = validarUrlPrivada(carga.urlCarga, idSolicitud, 'upload');
    const token = url.searchParams.get('token');
    if (!token) throw new Error('Token de carga ausente.');
    const { error } = await supabase.storage.from(bucketLegal).uploadToSignedUrl(
      carga.claveArchivo, token, archivo, { contentType: mime, upsert: false });
    if (error) throw new Error(`No fue posible subir el documento: ${error.message}`);
    const r = await coreApi.post<ResultadoMutacion>(
      `${rutaBase}/${idSolicitud}/evidencias-legales`,
      { tipoDocumento, claveArchivo: carga.claveArchivo, nombreOriginal: archivo.name });
    if (!r.success) throw new Error(r.mensaje || 'El documento fue cargado, pero no se confirmó su registro.');
    return r;
  }
};
