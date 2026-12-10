import { useEffect, useState, type FormEvent } from 'react';
import { toast } from 'sonner';
import { useLocation } from 'react-router-dom';
import { Plus, RefreshCw, Eye, Search, CalendarClock, FileClock } from 'lucide-react';
import { useAuth } from '../contexts/AuthContext';
import { PageHeader } from '../components/ui/PageHeader';
import { Card } from '../components/ui/Card';
import { Button } from '../components/ui/Button';
import { Input, Select } from '../components/ui/Field';
import { Modal } from '../components/ui/Modal';
import { Tabs } from '../components/ui/Tabs';
import { Table, TD, TH, TR } from '../components/ui/Table';
import { crmBackend, type CrmOperacionItem } from '../services/crmBackend';
import { RegularizacionPanel } from '../components/anulaciones/RegularizacionPanel';
import { ExpedienteLegalPanel } from '../components/anulaciones/ExpedienteLegalPanel';
import {PoliticaRetencionesPanel,VistaRetencionesPanel,RetencionInformativa} from '../components/anulaciones/PoliticaRetencionesPanel';
import {
  anulacionesBackend, evidenciasValidas, type EvidenciaLegal, type AccionGerencia, type RegularizacionAnulacion,
  type CategoriaMotivo, type EstadoSolicitud, type EventoAnulacion,
  type ResultadoRevision, type SolicitudAnulacion, type TipoOperacion, type IndicadoresAnulacion, type ResumenFinancieroAnulacion, type MoraAnulacion, type PropuestaLiquidacionAnulacion
} from '../services/anulacionesBackend';

type Pestaña = 'solicitudes' | 'finanzas' | 'legal' | 'regularizacion' | 'retenciones';
type Expediente = {
  idSolicitud: number;
  idUsuarioSolicitante: number | null;
  idOperacion: number;
  tipoOperacion: TipoOperacion;
  codigoOperacion: string;
  codigoLote?: string;
  comprador?: string | null; proyecto?: string | null; origen?: 'SISTEMA' | 'USUARIO';
  mora?: MoraAnulacion | null; resumenFinanciero?: ResumenFinancieroAnulacion; liquidacion?: PropuestaLiquidacionAnulacion | null;
  requiereRevisionFinanciera?: boolean;
  categoriaMotivo?: CategoriaMotivo;
  regularizacion?: RegularizacionAnulacion | null;
  estado: EstadoSolicitud;
  motivo: string;
  version: number;
  requiereRevisionLegal: boolean;
};
const ESTADOS: EstadoSolicitud[] = [
  'SOLICITADA', 'PENDIENTE_FINANZAS', 'PENDIENTE_LEGAL', 'EN_REVISION',
  'EJECUTADA', 'RECHAZADA', 'CANCELADA'
];
const CATEGORIAS: { codigo: CategoriaMotivo; nombre: string }[] = [
  { codigo: 'DESISTIMIENTO_CLIENTE', nombre: 'Desistimiento del cliente' },
  { codigo: 'MUTUO_ACUERDO', nombre: 'Mutuo acuerdo' },
  { codigo: 'ERROR_COMERCIAL', nombre: 'Error comercial' },
  { codigo: 'INCUMPLIMIENTO', nombre: 'Incumplimiento' },
  { codigo: 'OTRO', nombre: 'Otro motivo' }
];
const ACCIONES: { codigo: AccionGerencia; nombre: string }[] = [
  { codigo: 'INICIAR_REVISION', nombre: 'Iniciar revisión' },
  { codigo: 'DERIVAR_FINANZAS', nombre: 'Derivar a Finanzas' },
  { codigo: 'DERIVAR_LEGAL', nombre: 'Derivar a Asesoría Legal' },
  { codigo: 'APROBAR', nombre: 'Aprobar solicitud' },
  { codigo: 'EJECUTAR', nombre: 'Ejecutar anulación' },
  { codigo: 'RECHAZAR', nombre: 'Rechazar solicitud' }
];
const etiquetaEstado = (estado: EstadoSolicitud): string => ({ SOLICITADA: 'Solicitada', EN_REVISION: 'Pendiente de aprobación', PENDIENTE_FINANZAS: 'En evaluación financiera', PENDIENTE_LEGAL: 'En revisión legal', APROBADA: 'Pendiente de aprobación', RECHAZADA: 'Rechazada', EJECUTADA: 'Ejecutada', CANCELADA: 'Cancelada' })[estado];
const codigoExpediente = (id: number) => 'ANU-' + String(id).padStart(6, '0');
const dinero = (m: number, moneda?: string | null) => new Intl.NumberFormat('es-PE', { style: 'currency', currency: moneda || 'PEN' }).format(m);
const RESULTADOS: ResultadoRevision[] = ['CONFORME', 'OBSERVADA', 'NO_PROCEDE'];
const fecha = (valor?: string | null) => {
  if (!valor) return '—';
  const f = new Date(valor);
  return Number.isNaN(f.valueOf()) ? '—' : f.toLocaleString('es-PE', {
    timeZone: 'America/Lima', dateStyle: 'short', timeStyle: 'short'
  });
};
const estadoClass = (estado: EstadoSolicitud) => {
  if(estado==='EN_REVISION'||estado==='APROBADA')return 'bg-blue-50 text-blue-700';
  if (estado === 'EJECUTADA') return 'bg-emerald-50 text-emerald-700';
  if (estado === 'RECHAZADA' || estado === 'CANCELADA') return 'bg-rose-50 text-rose-700';
  return 'bg-amber-50 text-amber-800';
};
const resumenSolicitud = (s: SolicitudAnulacion): Expediente => ({
  idSolicitud: s.idSolicitud, idUsuarioSolicitante:s.idUsuarioSolicitante, idOperacion: s.idOperacion,
  tipoOperacion: s.tipoOperacion, codigoOperacion: s.codigoOperacion,
  codigoLote: s.codigoLote, estado: s.estado, motivo: s.motivo,
  comprador: s.comprador, proyecto: s.proyecto, origen: s.origen, mora: s.mora, resumenFinanciero: s.resumenFinanciero, liquidacion: s.liquidacion, regularizacion: s.regularizacion, categoriaMotivo: s.categoriaMotivo, requiereRevisionFinanciera: s.requiereRevisionFinanciera,
  version: s.version, requiereRevisionLegal: s.requiereRevisionLegal
});

export function Anulaciones() {
  const { can, user } = useAuth();
  const location=useLocation();
  const puedeVer = can('annulments.view');
  const puedeConfigurarRetencion=puedeVer&&user.roles.includes('Gerencia')&&can('annulments.approve');
  const comercial = puedeVer && can('sales.view');
  const decide = can('annulments.approve') || can('annulments.reject');
  const gerencia = puedeVer && decide;
  const verFinanzas = gerencia || (puedeVer && can('annulments.review_finance'));
  const verLegal = gerencia || (puedeVer && can('annulments.review_legal'));
  const finanzas = puedeVer && can('annulments.review_finance') && !decide;
  const legal = puedeVer && can('annulments.review_legal') && !decide;
  const puedeSolicitar = comercial && can('annulments.create');
  const accionesGerencia = ACCIONES.filter((accion) =>
    accion.codigo === 'RECHAZAR' ? can('annulments.reject') : can('annulments.approve'));

  const [tab, setTab] = useState<Pestaña>(comercial || gerencia ? 'solicitudes' : finanzas ? 'finanzas' : 'legal');
  const [items, setItems] = useState<SolicitudAnulacion[]>([]);
  const [cargando, setCargando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [estado, setEstado] = useState('');
  const [busqueda, setBusqueda] = useState('');
  const [busquedaAplicada, setBusquedaAplicada] = useState('');
  const [tipo, setTipo] = useState('');
  const [proyecto, setProyecto] = useState(''); const [proyectos, setProyectos] = useState<string[]>([]);
  const [origen, setOrigen] = useState(''); const [filtroMotivo, setFiltroMotivo] = useState('');
  const [desde, setDesde] = useState(''); const [hasta, setHasta] = useState('');
  const rangoInvalido = Boolean(desde && hasta && desde > hasta);
  const [pagina, setPagina] = useState(1);
  const [paginas, setPaginas] = useState(1);
  const [total, setTotal] = useState(0);
  const [indicadores, setIndicadores] = useState<IndicadoresAnulacion | null>(null);
  useEffect(() => { const t = window.setTimeout(() => { setPagina(1); setBusquedaAplicada(busqueda.trim()); }, 350); return () => window.clearTimeout(t); }, [busqueda]);
  const [revision, setRevision] = useState(0);
  const [seleccion, setSeleccion] = useState<Expediente | null>(null);
  const [politicaAplicable,setPoliticaAplicable]=useState<boolean|null>(null);
  const requiereDesglose=seleccion?.tipoOperacion==='VENTA'&&seleccion.categoriaMotivo==='DESISTIMIENTO_CLIENTE'&&politicaAplicable!==false;
  const [historial, setHistorial] = useState<EventoAnulacion[]>([]);
  const [documentosLegales, setDocumentosLegales] = useState<EvidenciaLegal[]>([]);
  const idEvidencia=seleccion?evidenciasValidas(documentosLegales,seleccion.idSolicitud,['SUSTENTO_CIERRE','ACUERDO_RESOLUCION'])[0]?.idEvidencia??null:null;
  const [accion, setAccion] = useState<AccionGerencia>('INICIAR_REVISION');
  const [resultado, setResultado] = useState<ResultadoRevision>('OBSERVADA');
  const [sustento, setSustento] = useState('');
  const [guardando, setGuardando] = useState(false);
  const [modoRetencion,setModoRetencion]=useState<'MONTO'|'PORCENTAJE'>('MONTO');
  const [retencion,setRetencion]=useState('');
  const [sustentoLiquidacion,setSustentoLiquidacion]=useState('');
  const recibidoCentavos=Math.round(Number(seleccion?.resumenFinanciero?.importeConfirmado??0)*100);
  const valorRetencion=Number(retencion);
  const retencionCentavos=modoRetencion==='PORCENTAJE'?Math.round(recibidoCentavos*valorRetencion/100):Math.round(valorRetencion*100);
  const retencionValida=retencion.trim()!==''&&Number.isFinite(valorRetencion)&&valorRetencion>=0&&Number.isSafeInteger(recibidoCentavos)&&Number.isSafeInteger(retencionCentavos)&&retencionCentavos<=recibidoCentavos&&(modoRetencion!=='PORCENTAJE'||valorRetencion<=100);
  const devolucionCalculada=retencionValida?(recibidoCentavos-retencionCentavos)/100:0;
  const retencionCalculada=retencionValida?retencionCentavos/100:0;

  const [nuevo, setNuevo] = useState(false);
  const [operaciones, setOperaciones] = useState<CrmOperacionItem[]>([]);
  const [cargandoOperaciones, setCargandoOperaciones] = useState(false);
  const [busquedaOperacion, setBusquedaOperacion] = useState('');
  const [tipoNueva, setTipoNueva] = useState<TipoOperacion>('SEPARACION');
  const [idOperacion, setIdOperacion] = useState('');
  const [categoria, setCategoria] = useState<CategoriaMotivo>('DESISTIMIENTO_CLIENTE');
  const [motivo, setMotivo] = useState('');

  const pestañas = [
    ...(comercial || gerencia ? [{ id: 'solicitudes', label: 'Anulaciones comerciales' }] : []),
    ...(verFinanzas ? [{ id: 'finanzas', label: 'Evaluación financiera' }] : []),
    ...(verLegal ? [{ id: 'legal', label: 'Asesoría Legal' }] : []),
    ...(gerencia || legal || finanzas ? [{ id: 'regularizacion', label: 'Aprobación y cierre' }] : []),
    ...(puedeConfigurarRetencion?[{id:'retenciones',label:'Retención por gastos administrativos'}]:[])
  ];

  useEffect(() => {
    if (tab==='retenciones'||!(comercial || gerencia || legal || finanzas)) return;
    if (rangoInvalido) { setItems([]); setCargando(false); setError('La fecha inicial no puede ser posterior a la final.'); return; }
    let activo = true;
    setCargando(true);
    setError(null);
    const cargar = async () => {
      try {
        const respuesta = await anulacionesBackend.listar({
          tipo, estado: tab === 'legal' ? 'PENDIENTE_LEGAL' : tab === 'finanzas' ? 'PENDIENTE_FINANZAS' : tab === 'regularizacion' ? 'REGULARIZACION' : estado,
          busqueda: busquedaAplicada, proyecto, origen, categoria: filtroMotivo, desde, hasta, pagina, tamano: 20
        });
        if (!activo) return;
        setItems(respuesta.items ?? []); setIndicadores(respuesta.indicadores ?? null); setProyectos(respuesta.proyectos ?? []);
        setPaginas(Math.max(1, respuesta.paginas ?? 1)); setTotal(respuesta.total ?? 0);
      } catch (err) {
        if (activo) setError(err instanceof Error ? err.message : 'No se pudo cargar la bandeja.');
      } finally {
        if (activo) setCargando(false);
      }
    };
    void cargar();
    return () => { activo = false; };
  }, [comercial, gerencia, legal, finanzas, tab, estado, busquedaAplicada, tipo, pagina, revision, proyecto, origen, filtroMotivo, desde, hasta, rangoInvalido]);

  useEffect(() => {
    if (!seleccion || !(comercial || gerencia || legal || finanzas)) { setHistorial([]); return; }
    let activo = true;
    anulacionesBackend.historial({
      tipo: seleccion.tipoOperacion,
      idOperacion: seleccion.idOperacion, pagina: 1, tamano: 30
    })
      .then((r) => { if (activo) setHistorial(r.items ?? []); })
      .catch(() => { if (activo) setHistorial([]); });
    return () => { activo = false; };
  }, [seleccion, comercial, gerencia, legal, finanzas]);

  const cargarOperaciones = async () => {
    setCargandoOperaciones(true);
    try {
      const r = await crmBackend.listarOperaciones({
        tipo: tipoNueva, busqueda: busquedaOperacion.trim(), pagina: 1, tamano: 100
      });
      setOperaciones(r.items ?? []);
    } catch (err) {
      setOperaciones([]);
      toast.error(err instanceof Error ? err.message : 'No fue posible consultar operaciones.');
    } finally {
      setCargandoOperaciones(false);
    }
  };
  useEffect(() => {
    if (!nuevo) return;
    setIdOperacion('');
    void cargarOperaciones();
    // Los cambios de tipo o apertura vuelven a buscar operaciones elegibles.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [nuevo, tipoNueva]);

  const esEjecucionSimple=(e:Expediente)=>!!e.resumenFinanciero&&!e.requiereRevisionLegal&&e.resumenFinanciero.pagosHistoricos===0&&e.resumenFinanciero.vouchersHistoricos===0&&e.resumenFinanciero.comprobantesVenta===0&&Number(e.resumenFinanciero.importeDeclarado)===0&&e.resumenFinanciero.planesAbiertos<=1&&e.resumenFinanciero.cuotasHistoricas===0;
  const accionesDisponibles = (e: Expediente) => accionesGerencia.filter(a => {
    if (e.estado === 'APROBADA'||e.estado==='EN_REVISION'||(e.estado==='SOLICITADA'&&!e.requiereRevisionFinanciera&&!e.requiereRevisionLegal)) return false;
    if (a.codigo === 'EJECUTAR') return false;
    if (a.codigo === 'INICIAR_REVISION') return e.estado === 'SOLICITADA';
    if (a.codigo === 'DERIVAR_FINANZAS') return e.estado !== 'PENDIENTE_FINANZAS';
    if (a.codigo === 'DERIVAR_LEGAL') return e.tipoOperacion === 'VENTA' && e.estado !== 'PENDIENTE_LEGAL';
    if (a.codigo === 'APROBAR') return false;
    return true;
  });
  const abrirExpediente = (e: Expediente) => {
    setPoliticaAplicable(null);setSeleccion(e);
    const preferida: AccionGerencia =
      e.estado === 'SOLICITADA' ? (e.requiereRevisionFinanciera?'DERIVAR_FINANZAS':e.requiereRevisionLegal?'DERIVAR_LEGAL':'APROBAR') : e.estado==='EN_REVISION'?'APROBAR':'DERIVAR_FINANZAS';
    const opciones = accionesDisponibles(e);
    setAccion(opciones.some(a => a.codigo === preferida) ? preferida : opciones[0]?.codigo ?? 'RECHAZAR');
    setResultado('CONFORME');
    setSustento('');
    setDocumentosLegales([]);
    setModoRetencion('MONTO'); setRetencion(e.liquidacion ? String(e.liquidacion.retencion) : e.resumenFinanciero?.importeConfirmado === 0 ? '0' : ''); setSustentoLiquidacion(e.liquidacion?.sustento ?? '');
  };

  // Los avisos enlazan al expediente exacto y se vuelven a validar con el JWT.
  useEffect(()=>{
    const params=new URLSearchParams(location.search);
    const id=Number(params.get('expediente'));
    if(!Number.isSafeInteger(id)||id<=0||!puedeVer)return;
    let activo=true;
    anulacionesBackend.listar({busqueda:codigoExpediente(id),pagina:1,tamano:20}).then(r=>{
      if(!activo)return;
      const item=r.items.find(x=>x.idSolicitud===id);
      if(!item){toast.error('El expediente no está disponible para tu usuario.');return;}
      const destino:Pestaña=item.estado==='PENDIENTE_FINANZAS'&&verFinanzas?'finanzas':item.estado==='PENDIENTE_LEGAL'&&verLegal?'legal':(item.estado==='APROBADA'||item.estado==='EN_REVISION'||item.estado==='EJECUTADA'||(item.estado==='SOLICITADA'&&!item.requiereRevisionFinanciera&&!item.requiereRevisionLegal))&&(gerencia||legal||finanzas)?'regularizacion':'solicitudes';
      if(!pestañas.some(p=>p.id===destino)){toast.info('El expediente cambió de etapa y ya no requiere una acción de tu rol.');return;}
      setTab(destino);setPagina(1);setBusqueda('');setBusquedaAplicada('');setEstado('');setProyecto('');setTipo('');setOrigen('');setFiltroMotivo('');setDesde('');setHasta('');
      abrirExpediente(resumenSolicitud(item));
    }).catch(err=>{if(activo)toast.error(err instanceof Error?err.message:'No se pudo abrir el expediente.');});
    return()=>{activo=false};
    // Se vuelve a consultar al navegar, incluso desde la misma pantalla.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  },[location.key,location.search,puedeVer,verFinanzas,verLegal,gerencia,legal,finanzas]);

  const solicitar = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    if (!idOperacion || !Number.isSafeInteger(Number(idOperacion)) || Number(idOperacion) <= 0 ||
      motivo.trim().length < 20 || motivo.trim().length > 2000) {
      toast.error('Selecciona una operación e indica un motivo de 20 a 2000 caracteres.');
      return;
    }
    setGuardando(true);
    try {
      const r = await anulacionesBackend.solicitar({
        tipoOperacion: tipoNueva, idOperacion: Number(idOperacion), categoriaMotivo: categoria, motivo: motivo.trim()
      });
      if (!r.success) throw new Error(r.mensaje || 'No fue posible registrar la solicitud.');
      toast.success(r.estadoSolicitud==='PENDIENTE_FINANZAS'?'Solicitud enviada automáticamente a Finanzas.':r.estadoSolicitud==='PENDIENTE_LEGAL'?'Solicitud enviada automáticamente a Legal.':'Solicitud registrada para decisión de Gerencia.');
      window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));
      setNuevo(false);
      setMotivo('');
      setPagina(1);
      setRevision((x) => x + 1);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Error al registrar la solicitud.');
    } finally { setGuardando(false); }
  };

  const proponerLiquidacion = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const s = seleccion; if (!s || !s.resumenFinanciero || guardando) return;
    const esCaducidad=tab==='regularizacion';
    const conforme=esCaducidad||resultado==='CONFORME';
    if(conforme&&requiereDesglose){toast.error('Consulta la política aplicable y utiliza la propuesta desglosada si corresponde.');return;}
    if((conforme&&!retencionValida)||sustentoLiquidacion.trim().length<40){toast.error('Completa el sustento y, si corresponde, una retención válida.');return;}
    const d=devolucionCalculada,r=retencionCalculada;
    setGuardando(true);
    try {
      const respuesta = esCaducidad?await anulacionesBackend.proponerLiquidacion(s.idSolicitud,{versionEsperada:s.version,devolucion:d,retencion:r,sustento:sustentoLiquidacion.trim()}):await anulacionesBackend.enviarEvaluacionFinanciera(s.idSolicitud,{versionEsperada:s.version,resultado,devolucion:conforme?d:null,retencion:conforme?r:null,sustento:sustentoLiquidacion.trim()});
      if (!respuesta.success) throw new Error(respuesta.mensaje || 'No se pudo guardar la propuesta.');
      toast.success(respuesta.estadoSolicitud==='PENDIENTE_LEGAL'?'Evaluación enviada a Asesoría Legal.':respuesta.estadoSolicitud==='EN_REVISION'?'Evaluación enviada a Gerencia.':respuesta.mensaje || 'Evaluación registrada.'); window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas')); setSeleccion(null); setRevision(x => x + 1);
    } catch (err) { toast.error(err instanceof Error ? err.message : 'No fue posible registrar la propuesta.'); } finally { setGuardando(false); }
  };
  const dictaminar = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const s = seleccion;
    if (!s) return;
    if (tab === 'solicitudes' && !accionesDisponibles(s).some((a) => a.codigo === accion)) {
      toast.error('No tienes permiso para realizar esta decisión.');
      return;
    }
    const texto = sustento.trim();
    const minimo = tab === 'solicitudes' ? 20 : 40;
    if (texto.length < minimo || texto.length > 2000) {
      toast.error(`Ingresa una justificación de ${minimo} a 2000 caracteres.`);
      return;
    }
    if (tab === 'legal' && resultado === 'CONFORME' && !idEvidencia) {
      toast.error('Para un dictamen conforme adjunta el sustento de cierre jurídico o acuerdo de resolución.');
      return;
    }
    if((tab==='legal'&&!legal)||(tab==='finanzas'&&!finanzas)){toast.error('Esta bandeja es de consulta para Gerencia.');return;}
    setGuardando(true);
    try {
      const r = tab === 'legal'
        ? await anulacionesBackend.revisarLegal(s.idSolicitud, {
          versionEsperada: s.version, resultado, sustento: texto, idEvidencia
        })
        : tab === 'finanzas'
          ? await anulacionesBackend.revisarFinanzas(s.idSolicitud, {
            versionEsperada: s.version, resultado, sustento: texto
          })
          : await anulacionesBackend.decidir(s.idSolicitud, {
            versionEsperada: s.version, accion, justificacion: texto
          });
      if (!r.success) throw new Error(r.mensaje || 'La operación no fue confirmada.');
      toast.success(r.mensaje || 'Decisión registrada.');
      window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));
      if(r.estadoSolicitud==='EN_REVISION')setTab('regularizacion');
      setSeleccion(null);
      setPagina(1);
      setRevision((x) => x + 1);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'No se pudo registrar la decisión.');
    } finally { setGuardando(false); }
  };

  if (!(comercial || gerencia || legal || finanzas)) {
    return <Card className="p-6 text-sm text-rose-700" role="alert">
      No tienes autorización para acceder al módulo de anulaciones.
    </Card>;
  }

  return <div className="space-y-5">
    <PageHeader title="Anulaciones comerciales"
      description="Control de solicitudes, incumplimientos, resolución contractual y trazabilidad de las operaciones."
      actions={<div className="flex gap-2">
        <Button icon={RefreshCw} onClick={() => setRevision((x) => x + 1)}>Actualizar</Button>
        {puedeSolicitar && <Button variant="primary" icon={Plus} onClick={() => setNuevo(true)}>Nueva solicitud</Button>}
      </div>} />

    {indicadores && (
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {[
          {
            nombre: 'Expedientes abiertos',
            valor: indicadores.abiertas,
            color: 'text-brand-900'
          },
          {
            nombre: 'Revisión financiera',
            valor: indicadores.finanzas,
            color: 'text-amber-700'
          },
          {
            nombre: 'Revisión legal',
            valor: indicadores.legal,
            color: 'text-brand-700'
          },
          {
            nombre: 'Anulaciones ejecutadas',
            valor: indicadores.ejecutadas,
            color: 'text-emerald-700'
          }
        ].map((k) => (
          <Card key={k.nombre} className="p-4">
            <p className="text-xs font-medium text-brand-500">
              {k.nombre}
            </p>
            <p className={`mt-2 text-2xl font-semibold tabular-nums ${k.color}`}>
              {k.valor}
            </p>
          </Card>
        ))}
      </div>
    )}

    <div className="grid gap-4 md:grid-cols-2">

      {/* Separaciones */}
      <div className="rounded-xl border border-blue-100 bg-blue-50/60 p-4">

        <div className="flex items-center gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-blue-100/80 text-blue-700">
            <CalendarClock className="h-5 w-5" />
          </div>

          <div>
            <h3 className="text-sm font-semibold text-brand-900">
              Separaciones
            </h3>
            <p className="text-xs font-medium text-blue-800">
              Vencimiento automático
            </p>
          </div>
        </div>

        <p className="mt-3 text-xs leading-relaxed text-brand-700">
          La reserva caduca al vencer el plazo establecido.
          Esto no implica la pérdida automática del abono;
          los pagos y comprobantes se conservan.
        </p>

      </div>

      {/* Ventas */}
      <div className="rounded-xl border border-blue-100 bg-blue-50/60 p-4">

        <div className="flex items-center gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-blue-100/80 text-blue-700">
            <FileClock className="h-5 w-5" />
          </div>

          <div>
            <h3 className="text-sm font-semibold text-brand-900">
              Ventas
            </h3>
            <p className="text-xs font-medium text-blue-800">
              Tres cuotas consecutivas
            </p>
          </div>
        </div>

        <p className="mt-3 text-xs leading-relaxed text-brand-700">
          La mora genera un expediente de anulación,
          sin resolver automáticamente el contrato.
        </p>

        <div className="mt-3 border-t border-blue-100 pt-2.5">
          <p className="text-xs leading-relaxed text-blue-800">
            <span className="font-semibold">
              Base legal — Art. 1561 del Código Civil:
            </span>{' '}
            Tres cuotas impagas, consecutivas o no, permiten
            solicitar la resolución del contrato o exigir el
            saldo pendiente.
          </p>
        </div>

      </div>

      {puedeVer&&<RetencionInformativa revision={revision}/>}
    </div>
    <Tabs active={tab} className="mb-4" items={pestañas}
      onChange={(id) => { setTab(id as Pestaña); setPagina(1); setSeleccion(null); }} />

    {tab==='retenciones'&&puedeConfigurarRetencion?<PoliticaRetencionesPanel onCambio={()=>setRevision(x=>x+1)}/>:<><Card className="overflow-hidden">
      <div className="space-y-3 border-b border-brand-100 p-4">
        {<>
          <div className="flex flex-wrap items-center gap-2">
            <div className="relative min-w-[200px] flex-1"><Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-brand-400" aria-hidden="true" /><Input aria-label="Buscar solicitudes" className="w-full pl-9" value={busqueda} onChange={e => setBusqueda(e.target.value)} placeholder="Cliente, lote, proyecto o código…" maxLength={120} /></div>
            <Select className="w-full sm:w-[200px]" aria-label="Proyecto" value={proyecto} onChange={e => { setProyecto(e.target.value); setPagina(1); }}><option value="">Todos los proyectos</option>{proyectos.map(x => <option key={x} value={x}>{x}</option>)}</Select>
            <Select className="w-full sm:w-[165px]" aria-label="Tipo" value={tipo} onChange={e => { setTipo(e.target.value); setPagina(1); }}><option value="">Todos los tipos</option><option value="SEPARACION">Separación</option><option value="VENTA">Venta</option></Select>
            <Select className="w-full sm:w-[175px]" aria-label="Origen" value={origen} onChange={e => { setOrigen(e.target.value); setPagina(1); }}><option value="">Todos los orígenes</option><option value="USUARIO">Manual</option><option value="SISTEMA">Automático</option></Select>
          </div>
          <div className="flex flex-wrap items-center gap-3">
            <Select className="w-full sm:w-[185px]" aria-label="Motivo" value={filtroMotivo} onChange={e => { setFiltroMotivo(e.target.value); setPagina(1); }}><option value="">Todos los motivos</option>{CATEGORIAS.map(x => <option key={x.codigo} value={x.codigo}>{x.nombre}</option>)}<option value="PLAZO_VENCIDO">Plazo vencido</option><option value="MORA_TRES_CUOTAS">Tres cuotas vencidas</option></Select>
            {tab === 'solicitudes' && <Select className="w-full sm:w-[185px]" aria-label="Estado" value={estado} onChange={e => { setEstado(e.target.value); setPagina(1); }}><option value="">Todos los estados</option>{ESTADOS.map(x => <option key={x} value={x}>{etiquetaEstado(x)}</option>)}</Select>}
            <label className="flex items-center gap-2 text-xs text-brand-600">Desde<Input className="w-[145px]" type="date" value={desde} onChange={e => { setDesde(e.target.value); setPagina(1); }} /></label>
            <label className="flex items-center gap-2 text-xs text-brand-600">Hasta<Input className="w-[145px]" type="date" value={hasta} onChange={e => { setHasta(e.target.value); setPagina(1); }} /></label>
            <button type="button" className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-md border border-brand-200 bg-white text-brand-700 hover:bg-brand-50" title="Limpiar filtros y actualizar" aria-label="Limpiar filtros y actualizar" onClick={() => { setBusqueda(''); setBusquedaAplicada(''); setTipo(''); setEstado(''); setProyecto(''); setOrigen(''); setFiltroMotivo(''); setDesde(''); setHasta(''); setPagina(1); setRevision(x => x + 1); }}><RefreshCw className="h-4 w-4" /></button>
          </div>
        </>}
        <p className="text-xs text-brand-500">{total} expediente(s)</p>
      </div>
      {cargando ? <p role="status" className="p-6 text-sm text-brand-600">Consultando bandeja…</p> :
        error ? <p role="alert" className="p-6 text-sm text-rose-700">{error}</p> :
          items.length === 0 ?
            <p className="p-6 text-sm text-brand-600">No se encontraron solicitudes para esta bandeja.</p> :

            <Table
              showOverflowHint={false}
              columnWidths={[145, 135, 235, 245, 250, 195, 80]}
              head={
                <>
                  <TH align="left">Fecha</TH>
                  <TH>Expediente</TH>
                  <TH>Operación / cliente</TH>
                  <TH>Proyecto / lote</TH>
                  <TH>Motivo</TH>
                  <TH>Estado</TH>
                  <TH align="center">Acción</TH>
                </>
              }
            >
              {items.map((s) => (
                <TR key={s.idSolicitud}>

                  {/* Fecha */}
                  <TD align="left">
                    <div className="whitespace-nowrap text-xs text-brand-800">
                      {new Date(s.fechaSolicitud).toLocaleDateString('es-PE', {
                        timeZone: 'America/Lima',
                        day: '2-digit',
                        month: '2-digit',
                        year: 'numeric'
                      })}
                    </div>

                    <div className="mt-1 whitespace-nowrap text-xs text-brand-500">
                      {new Date(s.fechaSolicitud).toLocaleTimeString('es-PE', {
                        timeZone: 'America/Lima',
                        hour: 'numeric',
                        minute: '2-digit'
                      })}
                    </div>
                  </TD>

                  {/* Expediente */}
                  <TD className="whitespace-nowrap text-xs font-semibold">
                    {codigoExpediente(s.idSolicitud)}
                  </TD>

                  {/* Operación / cliente */}
                  <TD>
                    <div className="font-medium text-brand-900">
                      {s.codigoOperacion}
                    </div>

                    <div className="mt-1 text-xs text-brand-600">
                      {s.comprador ?? 'Sin titular identificado'}
                    </div>
                  </TD>

                  {/* Proyecto / lote */}
                  <TD>
                    <div className="break-words font-medium leading-relaxed text-brand-800">
                      {s.proyecto ?? '—'}
                    </div>

                    <div className="mt-1 text-xs text-brand-500">
                      {s.codigoLote ?? '—'}
                    </div>
                  </TD>

                  {/* Motivo */}
                  <TD className="break-words text-xs leading-relaxed">
                    <p className="font-medium text-brand-800">
                      {s.categoriaMotivo === 'MORA_TRES_CUOTAS'
                        ? 'Mora de tres cuotas'
                        : s.categoriaMotivo === 'PLAZO_VENCIDO'
                          ? 'Plazo vencido'
                          : CATEGORIAS.find(
                            (c) => c.codigo === s.categoriaMotivo
                          )?.nombre ?? s.categoriaMotivo}
                    </p>

                    <p
                      className="mt-1 line-clamp-2 text-brand-500"
                      title={s.motivo}
                    >
                      {s.origen === 'SISTEMA' && s.categoriaMotivo === 'PLAZO_VENCIDO'
                        ? 'Caducidad automática de la reserva.'
                        : s.origen === 'SISTEMA' && s.categoriaMotivo === 'MORA_TRES_CUOTAS'
                          ? (s.mora?.cuotas?.length
                            ? `Detección automática de cuotas ${s.mora.cuotas.join(', ')}.`
                            : 'Incumplimiento detectado automáticamente.')
                          : s.motivo}
                    </p>
                  </TD>

                  {/* Estado */}
                  <TD>
                    <span
                      className={`inline-flex rounded-full px-2.5 py-1 text-xs font-medium ${tab==='regularizacion'&&!s.regularizacion?.cerrada?'bg-amber-50 text-amber-800':estadoClass(s.estado)}`}
                    >
                      {tab==='regularizacion'&&s.estado==='EJECUTADA'&&s.categoriaMotivo==='PLAZO_VENCIDO'&&!s.regularizacion?.cerrada?(s.liquidacion?.vigente?'Pendiente de aprobación':'Por conciliar / proponer'):etiquetaEstado(s.estado)}
                    </span>
                  </TD>

                  {/* Acción */}
                  <TD align="center">
                    <button
                      type="button"
                      title="Ver expediente"
                      aria-label={`Ver expediente ${codigoExpediente(s.idSolicitud)}`}
                      className="inline-flex h-9 w-9 items-center justify-center rounded-md border border-brand-200 bg-white text-brand-700 transition-colors hover:bg-brand-50"
                      onClick={() => {if(gerencia&&(s.estado==='EN_REVISION'||s.estado==='APROBADA'||(s.estado==='SOLICITADA'&&!s.requiereRevisionFinanciera&&!s.requiereRevisionLegal)))setTab('regularizacion');abrirExpediente(resumenSolicitud(s));}}
                    >
                      <Eye className="h-4 w-4" />
                    </button>
                  </TD>

                </TR>
              ))}
            </Table>
      }
      <div className="flex items-center justify-between border-t border-brand-100 p-3 text-xs">
        <span>Página {pagina} de {paginas}</span>
        <div className="flex gap-2">
          <Button size="sm" disabled={pagina <= 1} onClick={() => setPagina((x) => x - 1)}>Anterior</Button>
          <Button size="sm" disabled={pagina >= paginas} onClick={() => setPagina((x) => x + 1)}>Siguiente</Button>
        </div>
      </div>
    </Card></>}

    <Modal open={nuevo} onClose={() => { if (!guardando) setNuevo(false); }}
      width="max-w-2xl" title="Solicitar anulación comercial"
      description="El registro solo abre un expediente; no afecta la operación ni el lote.">
      <form className="space-y-4" onSubmit={(e) => void solicitar(e)}>
        <label className="block text-xs font-medium">Tipo de operación
          <Select value={tipoNueva} disabled={guardando} className="mt-1"
            onChange={(e) => setTipoNueva(e.target.value as TipoOperacion)}>
            <option value="SEPARACION">Separación</option><option value="VENTA">Venta</option>
          </Select>
        </label>
        <div className="flex flex-wrap gap-2">
          <Input aria-label="Buscar operaciones" className="min-w-0 flex-1"
            maxLength={120} value={busquedaOperacion} placeholder="Buscar por código, comprador o lote"
            onChange={(e) => setBusquedaOperacion(e.target.value)} />
          <Button disabled={cargandoOperaciones || guardando} onClick={() => void cargarOperaciones()}>
            {cargandoOperaciones ? 'Buscando…' : 'Buscar'}</Button>
        </div>
        <label className="block text-xs font-medium">Operación registrada
          <Select required value={idOperacion} disabled={guardando || cargandoOperaciones}
            className="mt-1" onChange={(e) => setIdOperacion(e.target.value)}>
            <option value="">Selecciona una operación</option>
            {operaciones.filter(op => tipoNueva === 'VENTA' ? ['PENDIENTE', 'CONFIRMADA', 'CONTRATADA'].includes(op.estado) : ['PENDIENTE', 'VIGENTE'].includes(op.estado)).map((op) => <option key={`${op.tipo}-${op.id}`} value={op.id}>
              {op.codigo} · {op.lote} · {op.comprador} · {op.estado}
            </option>)}
          </Select>
        </label>
        <label className="block text-xs font-medium">Motivo de la solicitud
          <Select className="mt-1" value={categoria} disabled={guardando}
            onChange={(e) => setCategoria(e.target.value as CategoriaMotivo)}>
            {CATEGORIAS.map((c) => <option key={c.codigo} value={c.codigo}>{c.nombre}</option>)}
          </Select>
        </label>
        <label className="block text-xs font-medium">Justificación (20–2000 caracteres)
          <textarea required minLength={20} maxLength={2000} rows={5}
            className="mt-1 w-full rounded-md border border-brand-200 p-3 text-sm"
            value={motivo} disabled={guardando} onChange={(e) => setMotivo(e.target.value)} />
        </label>
        <div className="flex justify-end gap-2">
          <Button disabled={guardando} onClick={() => setNuevo(false)}>Cancelar</Button>
          <Button type="submit" variant="primary" disabled={guardando || !idOperacion || motivo.trim().length < 20}>
            {guardando ? 'Registrando…' : 'Registrar solicitud'}</Button>
        </div>
      </form>
    </Modal>

    <Modal open={seleccion !== null} width="max-w-4xl"
      title={seleccion ? `Expediente ${codigoExpediente(seleccion.idSolicitud)}` : 'Expediente'}
      description={seleccion ? `${seleccion.codigoOperacion} · ${etiquetaEstado(seleccion.estado)}` : ''}
      onClose={() => { if (!guardando) setSeleccion(null); }}>
      {seleccion && <div className="space-y-4">
        {(finanzas||legal||can('annulments.approve'))&&seleccion.tipoOperacion==='VENTA'&&seleccion.categoriaMotivo==='DESISTIMIENTO_CLIENTE'&&<VistaRetencionesPanel key={seleccion.idSolicitud+'-'+seleccion.version} id={seleccion.idSolicitud} version={seleccion.version} soloHistorial={legal||['EJECUTADA','RECHAZADA','CANCELADA'].includes(seleccion.estado)} puedeEnviar={finanzas&&tab==='finanzas'&&seleccion.estado==='PENDIENTE_FINANZAS'} onBusy={setGuardando} onPolitica={setPoliticaAplicable} onDone={()=>{setSeleccion(null);setRevision(x=>x+1);toast.success('Propuesta desglosada enviada a revisión.');window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));}}/>}

        <Card className="p-4">
          <div className="grid gap-3 sm:grid-cols-2"><div><p className="text-xs text-brand-500">Cliente</p><p className="font-medium text-brand-900">{seleccion.comprador ?? '—'}</p></div><div><p className="text-xs text-brand-500">Proyecto / lote</p><p className="font-medium text-brand-900">{seleccion.proyecto ?? '—'} · {seleccion.codigoLote ?? '—'}</p></div></div>
          <p className="mt-4 text-xs font-semibold text-brand-500">Motivo comercial</p>
          <p className="mt-1 whitespace-pre-wrap text-sm text-brand-800">{seleccion.motivo}</p>
        </Card>

        <div className="rounded-lg border border-blue-100 bg-blue-50/60 p-4 text-xs leading-relaxed text-brand-700">
          <h3 className="mb-3 text-sm font-semibold text-brand-900">Ruta del expediente</h3>
          <ol className="space-y-2">
            {[
              {titulo:'Registro y clasificación',detalle:'El sistema identifica pagos, financiación y situación contractual.',activo:seleccion.estado==='SOLICITADA'},
              {titulo:'Evaluación financiera',detalle:seleccion.requiereRevisionFinanciera?'Finanzas verifica los cobros y envía un único dictamen con su propuesta de liquidación.':'No requerida según la clasificación actual.',activo:seleccion.estado==='PENDIENTE_FINANZAS'},
              {titulo:'Revisión legal',detalle:seleccion.requiereRevisionLegal?'Gerencia adjunta la evidencia y Legal revisa el contrato.':'No requerida en la evaluación inicial; el cierre puede exigir sustento jurídico.',activo:seleccion.estado==='PENDIENTE_LEGAL'},
              {titulo:'Aprobación y cierre',detalle:'Gerencia revisa los dictámenes y documentos, autoriza la liquidación y ejecuta el cierre en una única actuación. Si hay devolución, acredita el egreso real.',activo:['EN_REVISION','APROBADA'].includes(seleccion.estado)||(seleccion.estado==='SOLICITADA'&&!seleccion.requiereRevisionFinanciera&&!seleccion.requiereRevisionLegal)||(seleccion.estado==='EJECUTADA'&&!seleccion.regularizacion?.cerrada&&seleccion.categoriaMotivo==='PLAZO_VENCIDO')}
            ].map((paso,i)=><li key={paso.titulo} className={`flex gap-3 rounded-md p-2 ${paso.activo?'bg-blue-100/70':''}`}><span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-white font-semibold text-blue-800">{i+1}</span><div><p className="font-semibold text-brand-900">{paso.titulo}{paso.activo?' — Paso actual':''}</p><p>{paso.detalle}</p></div></li>)}
          </ol>
          {gerencia&&(tab==='finanzas'||tab==='legal')&&<p className="mt-2 font-medium">Vista de supervisión: el dictamen lo emite un revisor independiente.</p>}
          {seleccion.estado==='SOLICITADA'&&(seleccion.requiereRevisionFinanciera||seleccion.requiereRevisionLegal)&&<p className="mt-2 font-medium">Solicitud anterior a la clasificación automática: Gerencia debe derivarla desde esta bandeja.</p>}
        </div>
        {seleccion.mora && <Card className="border-amber-200 bg-amber-50/40 p-4"><h3 className="text-sm font-semibold text-amber-900">Incumplimiento detectado automáticamente</h3><p className="mt-2 text-sm">Cuotas consecutivas: {seleccion.mora.cuotas.join(', ')} · Saldo detectado: {dinero(seleccion.mora.saldo, seleccion.resumenFinanciero?.moneda)}</p><p className="mt-1 text-xs text-brand-600">Fecha de corte: {seleccion.mora.fechaCorte}. El saldo actual puede variar con nuevos cobros.</p></Card>}
        {seleccion.resumenFinanciero && <Card className="p-4"><h3 className="mb-3 text-sm font-semibold text-brand-900">Situación financiera actual</h3><div className="grid gap-3 sm:grid-cols-3">{[{ nombre: 'Confirmado', valor: dinero(seleccion.resumenFinanciero.importeConfirmado, seleccion.resumenFinanciero.moneda) }, { nombre: 'Conciliado', valor: dinero(seleccion.resumenFinanciero.importeConciliado, seleccion.resumenFinanciero.moneda) }, { nombre: 'Por revisar', valor: dinero(seleccion.resumenFinanciero.importeEnRevision, seleccion.resumenFinanciero.moneda) }, { nombre: 'Pagos registrados', valor: seleccion.resumenFinanciero.pagosHistoricos }, { nombre: 'Comprobantes de pago', valor: seleccion.resumenFinanciero.vouchersHistoricos + seleccion.resumenFinanciero.comprobantesVenta }, { nombre: 'Declaraciones por conciliar', valor: seleccion.resumenFinanciero.declaracionesPendientes }, { nombre: 'Importe declarado de venta', valor: dinero(seleccion.resumenFinanciero.importeDeclarado, seleccion.resumenFinanciero.moneda) }, { nombre: 'Planes abiertos', valor: seleccion.resumenFinanciero.planesAbiertos }, { nombre: 'Cuotas no anuladas', valor: seleccion.resumenFinanciero.cuotasNoAnuladas }].map(k => <div key={k.nombre} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-500">{k.nombre}</p><p className="mt-1 text-lg font-semibold tabular-nums text-brand-900">{k.valor}</p></div>)}</div><p className="mt-3 text-xs text-brand-600">Los importes declarados no acreditan recepción de dinero. No se ejecuta una devolución ni retención a partir de este resumen.</p></Card>}
        {seleccion.liquidacion && <Card className="p-4"><h3 className="text-sm font-semibold text-brand-900">Propuesta de liquidación</h3><p className="mt-2 text-sm">Devolver: <strong>{dinero(seleccion.liquidacion.devolucion, seleccion.liquidacion.moneda)}</strong> · Retener: <strong>{dinero(seleccion.liquidacion.retencion, seleccion.liquidacion.moneda)}</strong></p><p className="mt-1 text-xs text-brand-600">{seleccion.regularizacion?.liquidada?'Liquidación verificada':seleccion.regularizacion?.autorizada?'Autorizada por Gerencia':seleccion.liquidacion.vigente ? 'Pendiente de autorización y regularización' : 'No vigente: requiere una nueva propuesta'}</p><p className="mt-2 whitespace-pre-wrap text-xs text-brand-700">{seleccion.liquidacion.sustento}</p></Card>}
        {finanzas && ((tab === 'finanzas' && seleccion.estado === 'PENDIENTE_FINANZAS') || (tab === 'regularizacion' && seleccion.estado === 'EJECUTADA' && seleccion.categoriaMotivo === 'PLAZO_VENCIDO' && !seleccion.regularizacion?.autorizada)) && seleccion.resumenFinanciero && <form onSubmit={e => void proponerLiquidacion(e)} className="space-y-3 rounded-xl border border-brand-100 p-4">
          <h3 className="text-sm font-semibold text-brand-900">{tab==='finanzas'?'Evaluación financiera y propuesta de liquidación':'Proponer liquidación de separación vencida'}</h3>
          {tab==='finanzas'&&<label className="block text-xs font-medium">Resultado de la evaluación<Select className="mt-1" value={resultado} disabled={guardando} onChange={e=>setResultado(e.target.value as ResultadoRevision)}>{RESULTADOS.map(x=><option key={x} value={x}>{x==='CONFORME'?'Conforme':x==='OBSERVADA'?'Observada':'No procede'}</option>)}</Select></label>}
          {(tab==='regularizacion'||resultado==='CONFORME')&&<>
          {seleccion.tipoOperacion==='VENTA'&&seleccion.categoriaMotivo==='DESISTIMIENTO_CLIENTE'&&<p className="rounded-lg bg-accent-100 p-3 text-xs text-brand-900">Si existe una política aprobada aplicable al contrato, use la propuesta desglosada de la sección anterior. La propuesta manual no sustituye el desglose obligatorio al cierre.</p>}<p className="text-xs text-brand-600">El importe confirmado debe estar conciliado. La restitución, compensaciones y retenciones se evalúan según la ley y los pactos válidos. No se presume una penalidad del 100 % (art. 1563 del Código Civil).</p>
          {seleccion.tipoOperacion==='SEPARACION'&&<p className="rounded-lg bg-blue-50 p-3 text-xs text-brand-700">Política comercial: se propone retener el abono cuando las condiciones de separación válidas lo permiten. Una devolución excepcional debe justificarse y autorizarse por Gerencia. No se presume que toda retención sea procedente.</p>}
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="text-xs font-medium">Forma de calcular la retención<Select className="mt-1" value={modoRetencion} disabled={guardando} onChange={e=>{setModoRetencion(e.target.value as 'MONTO'|'PORCENTAJE');setRetencion(recibidoCentavos===0?'0':'');}}><option value="MONTO">Monto fijo</option><option value="PORCENTAJE">Porcentaje del importe recibido</option></Select></label>
            <label className="text-xs font-medium">{modoRetencion==='PORCENTAJE'?'Retención (%)':'Retención (monto)'}<Input className="mt-1" type="number" min="0" max={modoRetencion==='PORCENTAJE'?100:recibidoCentavos/100} step="0.01" required value={retencion} disabled={guardando} onChange={e=>setRetencion(e.target.value)}/></label>
          </div>
          {retencionValida&&<div className="grid gap-3 rounded-lg bg-brand-50 p-3 sm:grid-cols-2"><div><p className="text-xs text-brand-500">Retención propuesta</p><p className="mt-1 text-lg font-semibold tabular-nums">{dinero(retencionCalculada,seleccion.resumenFinanciero.moneda)}</p></div><div><p className="text-xs text-brand-500">Devolución a solicitar a Gerencia</p><p className="mt-1 text-lg font-semibold tabular-nums">{dinero(devolucionCalculada,seleccion.resumenFinanciero.moneda)}</p></div></div>}
          {!retencionValida&&retencion!==''&&<p className="text-xs text-rose-700">La retención no puede superar el 100 % ni el importe recibido.</p>}
          <p className="text-xs text-brand-600">Total recibido: <strong>{dinero(seleccion.resumenFinanciero.importeConfirmado, seleccion.resumenFinanciero.moneda)}</strong></p>
          </>}
          <label className="block text-xs font-medium">{tab==='finanzas'&&resultado!=='CONFORME'?'Motivo de la observación o no procedencia':'Sustento de la evaluación y liquidación'}<textarea className="mt-1 w-full rounded-md border border-brand-200 p-3 text-sm" rows={3} minLength={40} maxLength={2000} required value={sustentoLiquidacion} disabled={guardando} onChange={e => setSustentoLiquidacion(e.target.value)} /></label>
          <p className="rounded-lg bg-amber-50 p-3 text-xs text-amber-900">Toda retención requiere sustento y validación jurídica cuando corresponda. Esta propuesta no autoriza retenciones, no acredita reembolsos ni genera movimientos de caja.</p>
          <div className="flex justify-end"><Button type="submit" variant="primary" disabled={guardando || sustentoLiquidacion.trim().length<40 || ((tab==='regularizacion'||resultado==='CONFORME')&&(requiereDesglose||!retencionValida || seleccion.resumenFinanciero.importeConciliado !== seleccion.resumenFinanciero.importeConfirmado || seleccion.resumenFinanciero.importeEnRevision > 0 || seleccion.resumenFinanciero.declaracionesPendientes > 0 || seleccion.resumenFinanciero.desglosesPendientes > 0))}>{tab==='finanzas'?'Enviar evaluación financiera':'Enviar propuesta a revisión'}</Button></div>
        </form>}
        {seleccion.estado === 'APROBADA' && tab !== 'regularizacion' && accionesDisponibles(seleccion).length === 0 && <p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-900">Antes de ejecutar y liberar el lote se debe acreditar la resolución contractual cuando corresponda, la disponibilidad jurídica y la regularización financiera. La aprobación interna no sustituye estos requisitos.</p>}
        {tab !== 'regularizacion' && seleccion.tipoOperacion === 'VENTA' && seleccion.requiereRevisionLegal &&
          (legal || (gerencia && can('annulments.approve'))) &&
          <ExpedienteLegalPanel key={seleccion.idSolicitud}
            idSolicitud={seleccion.idSolicitud}
            puedeCargar={gerencia && can('annulments.approve') && seleccion.estado === 'PENDIENTE_LEGAL'}
            bloqueado={guardando}
            tiposCarga={['SUSTENTO_CIERRE','ACUERDO_RESOLUCION','INFORME_LEGAL','CARTA_NOTARIAL','OTRO_SUSTENTO']}
            onEvidencias={setDocumentosLegales} />}

        {tab === 'regularizacion' && <RegularizacionPanel key={seleccion.idSolicitud + '-' + seleccion.version} caso={seleccion} simple={esEjecucionSimple(seleccion)} gerencia={gerencia && can('annulments.approve')} puedeRechazar={can('annulments.reject')} onBusy={setGuardando} onDone={() => { setSeleccion(null); setRevision(x => x + 1); window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas')); }} />}
        {historial.length > 0 && <Card className="p-4">
          <h3 className="mb-2 text-sm font-semibold">Historial de la operación</h3>
          <ul className="max-h-48 space-y-2 overflow-y-auto text-xs text-brand-600">
            {historial.filter((h) => h.idSolicitud === seleccion.idSolicitud)
              .map((h) => <li key={h.idHistorial} className="border-b border-brand-100 pb-2">
                {fecha(h.fechaEvento)} · {h.evento.replace(/_/g, ' ')} · {h.origen === 'SISTEMA' ? 'Sistema' : h.nombreUsuarioActor || (String(h.idUsuarioActor)===user.id?user.name:`Usuario #${h.idUsuarioActor ?? '—'}`)}
                {h.motivo&&<p className="mt-1 whitespace-pre-wrap text-brand-700">{h.motivo}</p>}
              </li>)}
          </ul>
        </Card>}

        {((tab === 'solicitudes' && gerencia &&
          ['SOLICITADA', 'EN_REVISION', 'PENDIENTE_FINANZAS', 'PENDIENTE_LEGAL', 'APROBADA'].includes(seleccion.estado) && accionesDisponibles(seleccion).length > 0) ||
          (tab === 'legal' && legal && seleccion.estado === 'PENDIENTE_LEGAL')) &&
          <form className="space-y-3 rounded-lg border border-brand-100 p-4" onSubmit={(e) => void dictaminar(e)}>
            <h3 className="text-sm font-semibold">{tab === 'solicitudes' ? 'Decisión de Gerencia' : 'Dictamen jurídico independiente'}</h3>
            {tab === 'solicitudes' ? <Select value={accion} disabled={guardando}
              aria-label="Acción de Gerencia"
              onChange={(e) => setAccion(e.target.value as AccionGerencia)}>
              {accionesDisponibles(seleccion).map((x) => <option key={x.codigo} value={x.codigo}>{x.codigo==='DERIVAR_FINANZAS'&&seleccion.liquidacion?'Observar propuesta / devolver a Finanzas':x.nombre}</option>)}
            </Select> : <Select value={resultado} disabled={guardando}
              aria-label="Resultado de revisión"
              onChange={(e) => setResultado(e.target.value as ResultadoRevision)}>
              {RESULTADOS.map((x) => <option key={x} value={x}>{x.replace(/_/g, ' ')}</option>)}
            </Select>}
            
            <label className="block text-xs font-medium">Sustento obligatorio ({tab === 'solicitudes' ? '20' : '40'}–2000 caracteres)
              <textarea rows={4} maxLength={2000} required
                minLength={tab === 'solicitudes' ? 20 : 40} value={sustento}
                onChange={(e) => setSustento(e.target.value)} disabled={guardando}
                className="mt-1 w-full rounded-md border border-brand-200 p-3 text-sm" />
            </label>
            {tab === 'legal' && resultado === 'CONFORME' && <p className="text-xs text-amber-800">
              Adjunta el sustento de cierre o acuerdo de resolución efectivo. El dictamen conforme debe acreditar la eficacia de la resolución y su mecanismo, no solo la posibilidad de resolver el contrato.
            </p>}
            <div className="flex justify-end">
              <Button type="submit" variant="primary"
                disabled={guardando || sustento.trim().length < (tab === 'solicitudes' ? 20 : 40) ||
                  (tab === 'legal' && resultado === 'CONFORME' && !idEvidencia)}>
                {guardando ? 'Guardando…' : tab === 'solicitudes' && accion === 'EJECUTAR' ? 'Confirmar ejecución' : 'Registrar decisión'}</Button>
            </div>
          </form>}
      </div>}
    </Modal>
  </div>;
}
