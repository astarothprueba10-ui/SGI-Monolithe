import { nombreVisibleComprobante } from '../../utils/constanciaEfectivo';
import { useEffect, useRef, useState } from 'react';
import {useLocation} from 'react-router-dom';
import { EyeIcon, CheckCircle2Icon, AlertTriangleIcon, XCircleIcon, ArrowLeftIcon } from 'lucide-react';
import { toast } from 'sonner';
import { Card, CardHeader } from '../ui/Card';
import { Button, IconButton } from '../ui/Button';
import { Input, Select } from '../ui/Field';
import { Alert, EmptyState } from '../ui/Feedback';
import { Modal } from '../ui/Modal';
import { Table, TD, TH, TR } from '../ui/Table';
import { useAuth } from '../../contexts/AuthContext';
import {
  crmBackend, type CrmCobrosVentasPendientesPage, type CrmCobroVentaPendiente,
  type CrmCuentasVenta, type CrmDesgloseComprobanteVenta, type CrmObservacionCobroVenta,
} from '../../services/crmBackend';
import { moneySeparacion as currency } from './separacionesFinanceFormat';
import { Pagination } from '../ui/Pagination';
import { FiltrosSeparacion,useFiltrosSeparacion } from './FiltrosSeparacion';
const PAGE_SIZE=15;
const vistas=[{id:'TODOS',label:'Todas las ventas'},{id:'PENDIENTES',label:'Por verificar y conciliar'},{id:'CONCILIADAS',label:'Ventas conciliadas'},{id:'RECHAZADAS',label:'Ventas rechazadas'}] as const;
type Vista=typeof vistas[number]['id'];
const cerrado=(v:CrmCobroVentaPendiente)=>v.estadoFinanciero==='CONCILIADA'||v.estadoFinanciero==='RECHAZADA';
const estadoVenta=(v:CrmCobroVentaPendiente)=>v.estadoFinanciero==='CONCILIADA'?'Conciliada':v.estadoFinanciero==='RECHAZADA'?'Rechazada':v.subsanacionPendiente?'Observada':v.estadoRevision==='APROBADO'?'Por conciliar':v.subsanado?'Subsanada':'Por verificar';
const estiloVenta=(v:CrmCobroVentaPendiente)=>v.estadoFinanciero==='CONCILIADA'?'bg-emerald-50 text-emerald-700':v.estadoFinanciero==='RECHAZADA'||v.subsanacionPendiente?'bg-rose-50 text-rose-700':v.subsanado?'bg-violet-50 text-violet-700':v.estadoRevision==='APROBADO'?'bg-sky-50 text-sky-800':'bg-amber-50 text-amber-800';
const tipoCuentaVenta=(m:string)=>{const x=m.toLocaleLowerCase('es-PE');return x==='efectivo'?'CAJA':x.includes('yape')||x.includes('plin')?'BILLETERA_DIGITAL':x.includes('depósito')||x.includes('deposito')||x.includes('transferencia')?'BANCO':null;};


type Accion = 'APROBAR' | 'OBSERVAR' | 'CONCILIAR';
const fecha = (value: string) =>
  new Date(value).toLocaleDateString('es-PE',{timeZone:'America/Lima'});
const mensajeError = (e:unknown) => e instanceof Error ? e.message : 'Error de comunicación con Finanzas.';

export function CobrosVentasPendientesPanel({onCambio}:{onCambio?:()=>void}={}) {
  const { can } = useAuth();
  const filtros=useFiltrosSeparacion();
  const [tipoAbono,setTipoAbono]=useState('TODOS');
  const [vista,setVista]=useState<Vista>('TODOS');
  const [busqueda,setBusqueda] = useState('');
  const [consulta,setConsulta] = useState('');
  const [pagina,setPagina] = useState(1);
  const [revision,setRevision] = useState(0);
  const [datos,setDatos] = useState<CrmCobrosVentasPendientesPage|null>(null);
  const [cuentas,setCuentas] = useState<CrmCuentasVenta|null>(null);
  const [errorCuentas,setErrorCuentas] = useState('');
  const [cargando,setCargando] = useState(true);
  const [error,setError] = useState<string|null>(null);
  const [seleccion,setSeleccion] = useState<CrmCobroVentaPendiente|null>(null);
  const [accion,setAccion] = useState<Accion>('APROBAR');
  const [motivo,setMotivo] = useState('');
  const [idCuenta,setIdCuenta] = useState('');
  const [fechaOperacion,setFechaOperacion] = useState('');
  const [referencia,setReferencia] = useState('');
  const [observaciones,setObservaciones] = useState('');
  const [confirmado,setConfirmado] = useState(false);
  const [revisados,setRevisados] = useState<number[]>([]);
  const [procesando,setProcesando] = useState(false);
  const [abriendo,setAbriendo] = useState<number|null>(null);
  const [evidenciaObservacion,setEvidenciaObservacion]=useState<File|null>(null);
  const [detalleVenta,setDetalleVenta]=useState<CrmCobroVentaPendiente|null>(null);
  const location=useLocation(),avisoAbierto=useRef('');
  useEffect(()=>{const p=new URLSearchParams(location.search),codigo=p.get('codigo');if(p.get('subtab')==='ventas'&&codigo&&/^VTA-[A-Z0-9-]+$/.test(codigo)){setBusqueda(codigo);setConsulta(codigo);setPagina(1);setVista('TODOS');setTipoAbono('TODOS');setDetalleVenta(null);}},[location.key,location.search]);
  useEffect(()=>{const id=Number(new URLSearchParams(location.search).get('venta'));if(!id||avisoAbierto.current===location.key||cargando||!datos)return;const venta=datos.items.find(x=>x.idVenta===id);if(venta){avisoAbierto.current=location.key;setDetalleVenta(venta);}},[location.key,location.search,datos,cargando]);
  const [historialObservaciones,setHistorialObservaciones]=useState<CrmObservacionCobroVenta[]>([]);
  const [errorObservaciones,setErrorObservaciones]=useState('');
  const [cargandoObservaciones,setCargandoObservaciones]=useState(false);
  useEffect(()=>{
    if(!detalleVenta)return;
    let vigente=true;setCargandoObservaciones(true);setErrorObservaciones('');setHistorialObservaciones([]);
    void crmBackend.observacionesCobroVenta(detalleVenta.idVenta).then(r=>{if(vigente)setHistorialObservaciones(r.items);})
      .catch(e=>{if(vigente)setErrorObservaciones(mensajeError(e));}).finally(()=>{if(vigente)setCargandoObservaciones(false);});
    return()=>{vigente=false;};
  },[detalleVenta?.idVenta,revision]);
  const abrirEvidenciaObservacion=async(idVenta:number,idObservacion:string)=>{
    const ventana=window.open('about:blank','_blank');
    if(!ventana){toast.error('Permite las ventanas emergentes.');return;}
    ventana.opener=null;
    try{const r=await crmBackend.obtenerEvidenciaObservacion(idVenta,idObservacion);ventana.location.href=r.urlDescarga;}
    catch(e){ventana.close();toast.error('No se pudo abrir la evidencia',{description:mensajeError(e)});}
  };
  const [archivosAbiertos,setArchivosAbiertos] = useState<CrmCobroVentaPendiente|null>(null);
  const [detalleDocumento,setDetalleDocumento] = useState<{
    venta:CrmCobroVentaPendiente;
    desglose:CrmDesgloseComprobanteVenta;
    accion:Accion;
  }|null>(null);
  const [desgloseImportes,setDesgloseImportes] = useState<
    Record<number,{monto:string;numeroOperacion:string}>
  >({});
  const [editarDesglose,setEditarDesglose] = useState(false);
  const [confirmarDesglose,setConfirmarDesglose] = useState(false);
  const [revisadosDocumentos,setRevisadosDocumentos] = useState<number[]>([]);
  const [reinicio,setReinicio] = useState<CrmCobroVentaPendiente|null>(null);
  const [motivoReinicio,setMotivoReinicio] = useState('');
  const [rechazo,setRechazo]=useState<CrmCobroVentaPendiente|null>(null);
  const [motivoRechazo,setMotivoRechazo]=useState('');
  const [confirmarRechazo,setConfirmarRechazo]=useState(false);
  const ejecutarRechazo=async()=>{
    if(!rechazo||procesando||!confirmarRechazo||motivoRechazo.trim().length<10)return;
    setProcesando(true);
    try{
      await crmBackend.rechazarVentaPendienteFinanzas(rechazo.idVenta,motivoRechazo);
      setRechazo(null);setDetalleVenta(null);setRevision(x=>x+1);onCambio?.();
      window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));
      toast.success('Venta rechazada definitivamente');
    }catch(e){toast.error('No se pudo rechazar la venta',{description:mensajeError(e)});}
    finally{setProcesando(false);}
  };
  const [confirmarReinicio,setConfirmarReinicio] = useState(false);

  useEffect(()=>{
    const timer = window.setTimeout(()=>{setPagina(1);setConsulta(busqueda.trim().slice(0,120));},350);
    return ()=>window.clearTimeout(timer);
  },[busqueda]);
  useEffect(()=>{
    if(filtros.invalido){setDatos(null);setCargando(false);setError(null);return;}
    let vigente=true;
    setRevisados([]);setRevisadosDocumentos([]);
    setCargando(true);
    setError(null);
    void crmBackend.listarCobrosVentasPendientes({vista,busqueda:consulta,pagina,tamano:PAGE_SIZE,idProyecto:filtros.proyecto||undefined,idCuenta:filtros.cuenta||undefined,tipoAbono,metodo:filtros.metodo,desde:filtros.desde||undefined,hasta:filtros.hasta||undefined})
      .then(res=>{if(vigente){filtros.setProyectos(res.proyectos??[]);filtros.setCuentas(res.cuentasFiltro??[]);setDatos(res);if(pagina>res.paginas)setPagina(Math.max(1,res.paginas));}})
      .catch(err=>{
        if(vigente){setDatos(null);setError(mensajeError(err));}
      })
      .finally(()=>{if(vigente)setCargando(false);});
    return ()=>{vigente=false;};
  },[vista,consulta,pagina,revision,filtros.proyecto,tipoAbono,filtros.metodo,filtros.desde,filtros.hasta,filtros.cuenta,filtros.invalido]);
  useEffect(()=>{
    let vigente=true;
    void crmBackend.cuentasReceptorasVenta()
      .then(r=>{if(vigente){setCuentas(r);setErrorCuentas('');}})
      .catch(e=>{if(vigente)setErrorCuentas(mensajeError(e));});
    return ()=>{vigente=false;};
  },[revision]);

  const abrirArchivo = async (item:CrmCobroVentaPendiente,idComprobante=item.idComprobante) => {
    if (!idComprobante) return;
    // Se abre desde el click: el navegador no bloquea la ventana emergente.
    const ventana=window.open('about:blank','_blank');
    if(!ventana) {toast.error('Permite las ventanas emergentes para revisar el comprobante.');return;}
    ventana.opener=null;
    setAbriendo(item.idVenta);
    try {
      const res=await crmBackend.obtenerComprobanteVentaFinanzas(item.idVenta,idComprobante);
      if(!res.urlDescarga) throw new Error('No se recibió enlace de lectura.');
      ventana.location.replace(res.urlDescarga);
      setRevisados(old=>old.includes(item.idVenta)?old:[...old,item.idVenta]);
      setRevisadosDocumentos(old=>old.includes(idComprobante)?old:[...old,idComprobante]);
    } catch(e) {
      ventana.close();
      toast.error('No se pudo abrir la evidencia',{description:mensajeError(e)});
    } finally {setAbriendo(null);}
  };

  /** Total exacto en centavos; se evita redondear importes de banco implícitamente. */
  const montoCentavos=(value:string):number=>{
    if(!/^(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,2})?$/.test(value.trim()))return NaN;
    return Math.round(Number(value)*100);
  };
  const abrirDesglose=(venta:CrmCobroVentaPendiente)=>{
    const guardados=new Map(venta.desgloses.map(d=>[d.idComprobante,d] as const));
    setDesgloseImportes(Object.fromEntries(venta.archivos.map(archivo=>{
      const valor=guardados.get(archivo.idComprobante);
      return [archivo.idComprobante,{
        monto:valor?Number(valor.monto).toFixed(2):'',
        numeroOperacion:valor?.numeroOperacion??''
      }];
    })));
    setArchivosAbiertos(venta);
    setEditarDesglose(venta.desgloses.length===0);
    setConfirmarDesglose(false);
  };
  const guardarDesglose=async()=>{
    const venta=archivosAbiertos;
    if(!venta||procesando||!can('finance.edit')||!confirmarDesglose)return;
    if(venta.desgloses.some(d=>d.estado==='APROBADO'||d.estado==='CONCILIADO')){
      toast.error('No se puede cambiar una distribución ya aprobada o conciliada.');return;
    }
    const detalles=venta.archivos.map(archivo=>{
      const valor=desgloseImportes[archivo.idComprobante];
      return {idComprobante:archivo.idComprobante,
        monto:valor?.monto??'',numeroOperacion:valor?.numeroOperacion?.trim()??''};
    });
    const centavos=detalles.map(x=>montoCentavos(x.monto));
    if(centavos.some(x=>!Number.isSafeInteger(x)||x<=0)
       ||centavos.reduce((acc,n)=>acc+n,0)!==Math.round(Number(venta.montoOriginal)*100)){
      toast.error('Los importes deben ser positivos y sumar exactamente '+currency(venta.montoOriginal));return;
    }
    if(venta.metodoPago!=='Efectivo'&&detalles.some(x=>x.numeroOperacion.length<4)){
      toast.error('Identifica la referencia de cada transferencia o depósito.');return;
    }
    setProcesando(true);
    try{
      await crmBackend.configurarDesgloseVenta(venta.idVenta,detalles.map(x=>({
        idComprobante:x.idComprobante,monto:Number(x.monto),
        numeroOperacion:x.numeroOperacion||null
      })));
      toast.success('Desglose guardado para revisión',{
        description:'Cada comprobante se aprobará y conciliará en una sola operación. Guardar la distribución todavía no confirma dinero.'
      });
      setArchivosAbiertos(null);
      setRevision(n=>n+1);onCambio?.();
    }catch(e){toast.error('No se pudo guardar el desglose',{description:mensajeError(e)});}
    finally{setProcesando(false);}
  };
  const empezarDetalle=(
    venta:CrmCobroVentaPendiente,desglose:CrmDesgloseComprobanteVenta,accion:Accion
  )=>{
    setDetalleDocumento({venta,desglose,accion});setArchivosAbiertos(null);
    setMotivo('');setEvidenciaObservacion(null);setConfirmado(false);setIdCuenta(venta.idCuentaDeclarada?String(venta.idCuentaDeclarada):'');
    setFechaOperacion(venta.fechaOperacionDeclarada??'');setObservaciones('');setReferencia(desglose.numeroOperacion??'');
  };
  const enviarDetalle=async()=>{
    if(!detalleDocumento||procesando||!confirmado||!can('finance.edit'))return;
    const {venta,desglose,accion}=detalleDocumento;
    if(accion!=='OBSERVAR'&&venta.comprobantesObservados?.includes(desglose.idComprobante)){toast.error('Comercial debe subsanar el comprobante antes de aprobar.');return;}
    if(accion==='APROBAR'&&!revisadosDocumentos.includes(desglose.idComprobante)){
      toast.error('Debes abrir y revisar este comprobante original antes de aprobar.');return;
    }
    if(accion==='OBSERVAR'&&motivo.trim().length<10){
      toast.error('La observación requiere un motivo de al menos 10 caracteres.');return;
    }
    if(accion!=='OBSERVAR'&&(!venta.idCuentaDeclarada||!venta.fechaOperacionDeclarada||!cuentas?.cuentas.some(c=>c.idCuenta===Number(idCuenta)&&c.tipo===tipoCuentaVenta((seleccion??detalleDocumento?.venta)?.metodoPago??'')&&(!(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada||c.idCuenta===(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada))||!fechaOperacion||(
      venta.metodoPago!=='Efectivo'&&!desglose.numeroOperacion
    ))){
      toast.error('Se requiere cuenta, fecha y referencia bancaria configurada.');return;
    }
    setProcesando(true);
    try{
      if(accion!=='OBSERVAR'){
        const result=await crmBackend.conciliarDesgloseVenta(desglose.idDesglose,{
          idCuentaFinanciera:Number(idCuenta),fechaOperacion,observaciones:observaciones.trim()||null
        });
        toast.success('Comprobante conciliado contra cuenta real',{
          description:`Pago #${result.idPago} · ${currency(result.monto)} · ${result.comprobantesRestantes} comprobantes restantes`
        });
      }else if(accion==='OBSERVAR'){
        await crmBackend.observarCobroVenta(venta.idVenta,desglose.idComprobante,desglose.idDesglose,motivo,evidenciaObservacion);
        toast.success('Observación registrada',{description:'El cobro continúa pendiente; no se confirmó dinero.'});
      }
      setDetalleDocumento(null);setRevision(n=>n+1);onCambio?.();
    }catch(e){toast.error('No se completó la decisión financiera',{description:mensajeError(e)});}
    finally{setProcesando(false);}
  };

  /** Gerencia restablece solo evidencia no conciliada, preservando registro histórico. */
  const ejecutarReinicio=async()=>{
    if(!reinicio||procesando||!cuentas?.puedeConfigurar||!can('finance.edit')
       ||motivoReinicio.trim().length<10||!confirmarReinicio)return;
    setProcesando(true);
    try{
      await crmBackend.reiniciarDesgloseVenta(reinicio.idVenta,motivoReinicio);
      toast.success('Revisión documental reiniciada',{
        description:'El evento quedó auditado. No se anularon ingresos ni contratos.'
      });
      setReinicio(null);setArchivosAbiertos(null);
      setMotivoReinicio('');setRevision(x=>x+1);onCambio?.();
    }catch(e){
      toast.error('No se pudo reiniciar el desglose',{description:mensajeError(e)});
    }finally{setProcesando(false);}
  };

  const empezar=(item:CrmCobroVentaPendiente,tipo:Accion)=>{
    setSeleccion(item);setAccion(tipo);setDetalleVenta(null);
    setMotivo('');setEvidenciaObservacion(null);setConfirmado(false);setIdCuenta(item.idCuentaDeclarada?String(item.idCuentaDeclarada):'');setFechaOperacion(item.fechaOperacionDeclarada??'');
    setReferencia(item.numeroOperacion??'');setObservaciones('');
  };
  const enviar=async()=>{
    if(!seleccion||procesando||!can('finance.edit'))return;
    const esConciliar=accion!=='OBSERVAR';
    if(esConciliar&&(!seleccion.idCuentaDeclarada||!seleccion.fechaOperacionDeclarada)){toast.error('Faltan datos originales. Solicita subsanación a Comercial.');return;}
    if(esConciliar&&seleccion.subsanacionPendiente){toast.error('Comercial debe subsanar el comprobante antes de aprobar.');return;}
    if(!confirmado){toast.error('Confirma que revisaste los datos de esta decisión.');return;}
    if(accion==='APROBAR'&&!revisados.includes(seleccion.idVenta)){
      toast.error('Abre primero el comprobante original para revisarlo.');return;
    }
    if(accion==='OBSERVAR'&&motivo.trim().length<10){
      toast.error('Registra un motivo de observación de al menos 10 caracteres.');return;
    }
    if(esConciliar&&(!cuentas?.cuentas.some(c=>c.idCuenta===Number(idCuenta)&&c.tipo===tipoCuentaVenta((seleccion??detalleDocumento?.venta)?.metodoPago??'')&&(!(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada||c.idCuenta===(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada))||!fechaOperacion||(seleccion.metodoPago!=='Efectivo'&&!referencia.trim()))){
      toast.error('Selecciona una cuenta real, fecha y referencia bancaria.');return;
    }
    setProcesando(true);
    try{
      if(esConciliar){
        const r=await crmBackend.conciliarCobroVenta(seleccion.idVenta,{
          idCuentaFinanciera:Number(idCuenta),fechaOperacion,numeroOperacion:referencia.trim()||null,
          observaciones:observaciones.trim()||null
        });
        toast.success('Cobro conciliado y registrado',{description:
          `Pago #${r.idPago} · Movimiento #${r.idMovimiento} · ${currency(r.monto)}`});
      }else if(accion==='OBSERVAR'){
        await crmBackend.observarCobroVenta(seleccion.idVenta,seleccion.idComprobante??null,null,motivo,evidenciaObservacion);
        toast.success('Observación registrada: el cobro continúa pendiente');
      }
      setSeleccion(null);
      setRevision(n=>n+1);onCambio?.();window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));
    }catch(e){toast.error('No se pudo completar la operación',{description:mensajeError(e)});}
    finally{setProcesando(false);}
  };

  return <div className="space-y-4">
    <Card><CardHeader title="Control financiero de ventas" description="Consulta el historial de iniciales y contado, y revisa los comprobantes sin perder las operaciones conciliadas o rechazadas."/><div className="space-y-3 px-5 py-4"><div className="flex flex-wrap gap-2" role="group" aria-label="Estados de ventas">{vistas.map(v=><button type="button" key={v.id} aria-pressed={vista===v.id} onClick={()=>{setVista(v.id);setPagina(1);}} className={'rounded-md border px-3 py-2 text-xs font-medium '+(vista===v.id?'border-brand-900 bg-brand-900 text-white':'border-brand-200 bg-white text-brand-700 hover:bg-brand-50')}>{v.label}</button>)}</div><p className="text-xs text-brand-500">Las ventas conciliadas y rechazadas se conservan para consulta y auditoría.</p></div></Card>
    <Card>
      <CardHeader title={vistas.find(v=>v.id===vista)?.label??'Ventas'}
        description="Consulta el estado de cada cobro y su expediente."

      />
      <div className="p-4">
        <FiltrosSeparacion f={filtros} mostrarCuenta fechaLabel="Venta" search={busqueda} onSearchChange={setBusqueda}
          searchLabel="Buscar cobro de venta" placeholder="Venta, contrato, comprador o lote..."
          onChange={()=>setPagina(1)}
          onReset={()=>{setBusqueda('');setConsulta('');setTipoAbono('TODOS');setPagina(1);setRevision(n=>n+1);}}
          tipoAbono={<Select className="w-full sm:w-[190px] sm:shrink-0" aria-label="Tipo de abono" value={tipoAbono} onChange={e=>{setTipoAbono(e.target.value);setPagina(1);}}>
            <option value="TODOS">Todos los tipos de abono</option><option value="INICIAL">Inicial financiada</option><option value="CONTADO">Contado</option>
          </Select>}/>
      </div>
      {datos && !error && <div className="flex flex-wrap items-center gap-6 border-b border-brand-100 px-5 py-3 text-xs text-brand-600">
        <span>Por verificar: <strong className="text-brand-900">{datos.porVerificar}</strong></span>
        <span>Por conciliar: <strong className="text-brand-900">{datos.porConciliar}</strong></span>
        <span>Importe sin confirmar: <strong className="text-brand-900">{currency(datos.montoPendiente)}</strong></span>
      </div>}
      {errorCuentas && <div className="px-4 pt-3"><Alert tone="danger" title="No se pudieron consultar cuentas">{errorCuentas}</Alert></div>}
      {cuentas && cuentas.cuentas.length===0 && <div className="px-4 pt-3">
        <Alert tone="warning" title="No existe una cuenta receptora real habilitada">
          Puedes revisar las evidencias, pero la conciliación se mantendrá bloqueada
          hasta configurar en Financiamiento y pagos una cuenta real, activa y compatible con el medio de pago.
        </Alert>
      </div>}
      {error && <div className="p-4"><Alert tone="danger" title="No se pudo consultar la bandeja">{error}</Alert></div>}
      {cargando && <p className="p-5 text-sm text-brand-500">Consultando pagos de ventas…</p>}
      {!cargando && !error && datos?.total===0 &&
        <EmptyState title="Sin ventas en esta sección" description="No existen operaciones para los filtros seleccionados."/>}
      {!cargando && !error && Boolean(datos?.total) &&
        <Table showOverflowHint={false} columnWidths={[90,180,170,210,110,130,150,110,115,88]} head={<>
          <TH>Fecha</TH><TH>Venta / contrato</TH><TH>Comprador</TH><TH>Proyecto / lote</TH>
          <TH>Tipo de abono</TH><TH>Método de pago</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Revisión</TH><TH align="center">Acción</TH>
        </>}>
          {datos?.items.map(item=><TR key={item.idVenta}>
            <TD className="whitespace-nowrap">{fecha(item.fechaVenta)}</TD>
            <TD><p className="font-semibold text-brand-900">{item.codigoVenta}</p><p className="text-xs text-brand-500">{item.codigoContrato??'Sin contrato'}</p></TD>
            <TD>{item.comprador??'Sin titular identificado'}</TD>
            <TD><p>{item.proyecto}</p><p className="text-xs text-brand-500">{item.codigoLote}</p></TD>
            <TD>{item.tipoAbono==='INICIAL'?'Inicial financiada':'Contado'}</TD>
            <TD>{item.metodoPago}</TD><TD>{item.cuentaReceptora??'Sin cuenta registrada'}</TD>
            <TD align="right" className="whitespace-nowrap font-semibold tabular-nums">{currency(cerrado(item)?item.montoOriginal:item.montoPendiente)}</TD>
            <TD><span className={'inline-flex rounded-full px-2 py-1 text-xs font-medium '+estiloVenta(item)}>{estadoVenta(item)}</span></TD>
            <TD align="center"><IconButton icon={EyeIcon} label="Ver detalle del cobro" className="border-brand-200 bg-white text-brand-700" onClick={()=>setDetalleVenta(item)}/></TD>
          </TR>)}
        </Table>}
      {datos&&!cargando&&!error&&<Pagination page={pagina} pageSize={PAGE_SIZE} total={datos.total} onPageChange={setPagina}/>}

    </Card>

    <Modal open={detalleVenta!==null} onClose={()=>setDetalleVenta(null)} width="max-w-3xl"
      title="Detalle del cobro" description={detalleVenta?.codigoVenta}
      footer={<div className="flex w-full flex-wrap items-center justify-end gap-2">
        {detalleVenta&&!cerrado(detalleVenta)&&can('finance.edit')&&detalleVenta.estadoRevision==='PENDIENTE'&&detalleVenta.comprobantes<=1&&<>
          <Button variant="secondary" icon={AlertTriangleIcon} onClick={()=>empezar(detalleVenta,'OBSERVAR')}>Observar</Button>
          {detalleVenta.comprobantes===1&&!detalleVenta.subsanacionPendiente&&<Button variant="primary" icon={CheckCircle2Icon} onClick={()=>empezar(detalleVenta,'APROBAR')}>Aprobar y conciliar</Button>}
        </>}
        {detalleVenta&&!cerrado(detalleVenta)&&can('finance.edit')&&can('sales.scope_all')&&detalleVenta.estadoVenta==='PENDIENTE'&&detalleVenta.estadoContrato==='PENDIENTE_FIRMA'&&!detalleVenta.comprobantesConciliados&&!detalleVenta.comprobantesAprobados&&<Button variant="danger" icon={XCircleIcon} onClick={()=>{setRechazo(detalleVenta);setMotivoRechazo('');setConfirmarRechazo(false);setDetalleVenta(null);}}>Rechazar venta</Button>}
        {detalleVenta&&!cerrado(detalleVenta)&&can('finance.edit')&&detalleVenta.estadoRevision==='APROBADO'&&detalleVenta.comprobantes===1&&
          <Button variant="primary" icon={CheckCircle2Icon} disabled={!cuentas?.cuentas.length} onClick={()=>empezar(detalleVenta,'CONCILIAR')}>Conciliar cobro</Button>}
        <Button variant="secondary" className="sm:ml-3" onClick={()=>setDetalleVenta(null)}>Cerrar</Button>
      </div>}>
      {detalleVenta&&<div className="space-y-4">
        <p className="text-sm font-semibold text-brand-900">{currency(cerrado(detalleVenta)?detalleVenta.montoOriginal:detalleVenta.montoPendiente)} · {detalleVenta.metodoPago}</p>
        <p className="text-xs text-brand-600">Cuenta receptora: {detalleVenta.cuentaReceptora??'Sin cuenta registrada'}</p>
        <p className="text-xs text-brand-600">Revisión: {estadoVenta(detalleVenta)}</p>
        {detalleVenta.motivoRechazo&&<Alert tone="danger" title="Motivo de rechazo">{detalleVenta.motivoRechazo}</Alert>}
        {detalleVenta.subsanacionPendiente===true&&detalleVenta.observacion&&<p className="text-xs text-amber-800 break-words">{detalleVenta.observacion}</p>}
        {detalleVenta.subsanacionPendiente&&<Alert tone="warning" title="Pendiente de subsanación">Comercial debe corregir el comprobante observado desde el expediente de venta antes de aprobarlo.</Alert>}
        {detalleVenta.comprobantes===0?<p className="text-sm text-amber-800">Venta sin comprobante original. No se puede aprobar el cobro.</p>:
          detalleVenta.comprobantes===1?<Button variant="secondary" icon={EyeIcon} disabled={abriendo===detalleVenta.idVenta} onClick={()=>void abrirArchivo(detalleVenta)}>{detalleVenta.archivos[0]?.nombreArchivo?.startsWith('DECLARACION-EFECTIVO-PENDIENTE-')?'Ver declaración de efectivo':'Ver comprobante original'}</Button>:
          <Button variant="secondary" onClick={()=>{abrirDesglose(detalleVenta);setDetalleVenta(null);}}>Revisar comprobantes individuales</Button>}
        <div className="space-y-2 border-t border-brand-100 pt-3">
          <h3 className="text-sm font-semibold text-brand-900">Historial de observaciones</h3>
          {cargandoObservaciones?<p className="text-xs text-brand-500">Consultando…</p>:errorObservaciones?<p role="alert" className="text-xs text-rose-700">{errorObservaciones}</p>:
            historialObservaciones.length===0?<p className="text-xs text-brand-500">Sin observaciones nuevas registradas.</p>:
            historialObservaciones.map(o=><div key={o.idObservacion} className="rounded-lg border border-brand-100 p-3 text-sm">
              <p className="whitespace-pre-wrap break-words">{o.motivo}</p><p className="mt-1 text-xs text-brand-500">{fecha(o.fecha)}</p>
              {o.nombreArchivo&&<Button size="sm" variant="ghost" icon={EyeIcon} onClick={()=>void abrirEvidenciaObservacion(detalleVenta.idVenta,o.idObservacion)}>Ver evidencia de observación</Button>}
            </div>)}
        </div>
      </div>}
    </Modal>

    <Modal open={archivosAbiertos!==null}
      onClose={()=>{if(!procesando)setArchivosAbiertos(null);}}
      width="max-w-3xl" title="Detalle de comprobantes y pagos individuales"
      description={archivosAbiertos?.codigoVenta}
      footer={editarDesglose&&archivosAbiertos&&can('finance.edit')?<>
        <Button variant="secondary" disabled={procesando}
          onClick={()=>setArchivosAbiertos(null)}>Cancelar</Button>
        <Button variant="primary" disabled={procesando||!confirmarDesglose}
          onClick={()=>void guardarDesglose()}>
          {procesando?'Guardando…':'Guardar distribución de importes'}
        </Button>
      </>:undefined}>
      <div className="space-y-4">
        <Alert tone="warning" title="Un comprobante = un abono identificable">
          La suma del desglose debe coincidir con el importe pendiente original.
          Cada evidencia se revisará y conciliará con una referencia y cuenta real.
          No se permite atribuir el mismo abono bancario a varios contratos.
        </Alert>
        {archivosAbiertos&&<div className="flex flex-wrap gap-4 rounded-lg bg-brand-50 px-4 py-3 text-xs text-brand-800">
          <span>Venta: <strong>{currency(archivosAbiertos.montoOriginal)}</strong></span>
          <span>Sin confirmar: <strong>{currency(archivosAbiertos.montoPendiente)}</strong></span>
          <span>Conciliados: <strong>{archivosAbiertos.comprobantesConciliados}/{archivosAbiertos.comprobantes}</strong></span>
        </div>}
        {archivosAbiertos?.archivos.map(archivo=>{
          const d=archivosAbiertos.desgloses.find(x=>x.idComprobante===archivo.idComprobante);
          const val=desgloseImportes[archivo.idComprobante];
          return <div key={archivo.idComprobante}
            className="space-y-3 rounded-xl border border-brand-200 p-4">
            <div className="flex flex-wrap items-start justify-between gap-2">
              <div className="min-w-0">
                <p className="break-all text-xs font-semibold text-brand-900">{nombreVisibleComprobante(archivo.nombreArchivo,archivosAbiertos.tipoAbono==='INICIAL'?'Inicial':'Contado')}</p>
                <p className="mt-1 text-xs text-brand-500">
                  Estado: {d?.estado??archivo.estadoRevision} · {archivo.tipoMime}
                </p>
                {d?.motivo&&<p className="mt-1 text-xs text-amber-700">Observación: {d.motivo}</p>}
                {d?.idPago&&<p className="mt-1 text-xs text-emerald-700">
                  Conciliado · Pago #{d.idPago}
                </p>}
              </div>
              <Button size="sm" variant="secondary" icon={EyeIcon}
                disabled={abriendo!==null}
                onClick={()=>{if(archivosAbiertos)void abrirArchivo(archivosAbiertos,archivo.idComprobante);}}>
                Ver evidencia privada
              </Button>
            </div>
            {editarDesglose? <div className="grid gap-3 sm:grid-cols-2">
              <label className="text-xs font-semibold text-brand-700">
                Importe de este comprobante *
                <Input type="number" min="0.01" step="0.01" className="mt-1"
                  value={val?.monto??''}
                  onChange={e=>setDesgloseImportes(old=>({
                    ...old,[archivo.idComprobante]:{
                      monto:e.target.value,
                      numeroOperacion:old[archivo.idComprobante]?.numeroOperacion??''
                    }
                  }))}/>
              </label>
              <label className="text-xs font-semibold text-brand-700">
                Referencia de operación bancaria
                <Input className="mt-1" maxLength={100}
                  value={val?.numeroOperacion??''}
                  onChange={e=>setDesgloseImportes(old=>({
                    ...old,[archivo.idComprobante]:{
                      monto:old[archivo.idComprobante]?.monto??'',
                      numeroOperacion:e.target.value
                    }
                  }))}/>
              </label>
            </div>: d&& <div className="flex flex-wrap items-center justify-between gap-3 text-xs">
              <p className="font-medium text-brand-900">
                {currency(d.monto)} · Referencia: {d.numeroOperacion||'Efectivo sin referencia'}
              </p>
              {can('finance.edit')&&d.estado==='PENDIENTE'&&!archivosAbiertos?.comprobantesObservados?.includes(d.idComprobante)&&<>
                <Button size="sm" variant="secondary" icon={CheckCircle2Icon}
                  onClick={()=>empezarDetalle(archivosAbiertos!,d,'APROBAR')}>
                  Aprobar y conciliar
                </Button>
                <Button size="sm" variant="ghost"
                  onClick={()=>empezarDetalle(archivosAbiertos!,d,'OBSERVAR')}>
                  Observar
                </Button>
              </>}
              {can('finance.edit')&&d.estado==='APROBADO'&&
                <Button size="sm" variant="primary" disabled={!cuentas?.cuentas.length}
                  onClick={()=>empezarDetalle(archivosAbiertos!,d,'CONCILIAR')}>
                  Conciliar este abono
                </Button>}
            </div>}
          </div>;
        })}
        {archivosAbiertos&&can('finance.edit')
          &&archivosAbiertos.desgloses.length>0
          &&archivosAbiertos.desgloses.every(d=>d.estado==='PENDIENTE'||d.estado==='OBSERVADO')
          &&<Button variant="secondary" size="sm"
            onClick={()=>{setEditarDesglose(true);setConfirmarDesglose(false);}}>
            Corregir distribución (con auditoría)
          </Button>}
        {archivosAbiertos&&cuentas?.puedeConfigurar&&can('finance.edit')
          &&archivosAbiertos.desgloses.length>1
          &&archivosAbiertos.desgloses.some(d=>d.estado==='APROBADO'||d.estado==='OBSERVADO')
          &&archivosAbiertos.desgloses.every(d=>d.estado!=='CONCILIADO'&&!d.idPago)
          &&<Button variant="secondary" size="sm" onClick={()=>{
            setMotivoReinicio('');setConfirmarReinicio(false);setReinicio(archivosAbiertos);
          }}>
            Reiniciar revisión de comprobantes (Gerencia)
          </Button>}
        {editarDesglose&&archivosAbiertos&&<div className="space-y-3 rounded-lg bg-brand-50 p-4">
          <p className="text-xs font-semibold text-brand-900">
            Total digitado: {currency(archivosAbiertos.archivos.reduce((total,archivo)=>
              total+Math.max(0,montoCentavos(desgloseImportes[archivo.idComprobante]?.monto??'')||0)/100,0))}
          </p>
          <p className="text-xs text-brand-600">
            Debe coincidir con {currency(archivosAbiertos.montoOriginal)}. La distribución
            aún no acredita pagos ni modifica los contratos.
          </p>
          <label className="flex items-start gap-2 text-xs text-brand-700">
            <input type="checkbox" checked={confirmarDesglose}
              onChange={e=>setConfirmarDesglose(e.target.checked)}/>
            Confirmo que contrasté los importes y las referencias con cada comprobante original.
          </label>
        </div>}
      </div>
    </Modal>

    <Modal open={rechazo!==null} onClose={()=>{if(!procesando)setRechazo(null);}} width="max-w-lg" title="Rechazo definitivo de venta" description={rechazo?.codigoVenta}
      footer={<><Button variant="secondary" disabled={procesando} onClick={()=>setRechazo(null)}>Cancelar</Button><Button variant="danger" disabled={procesando||!confirmarRechazo||motivoRechazo.trim().length<10} onClick={()=>void ejecutarRechazo()}>Confirmar rechazo</Button></>}>
      <div className="space-y-3"><Alert tone="warning" title="Cierre definitivo">Solo procede sin cobros válidos ni evidencia aprobada, sin contrato firmado y sin actividad de financiación. El lote se libera únicamente si no tiene otra operación vigente. Si hay dinero recibido, utiliza Anulaciones.</Alert>
      <label className="block text-xs font-semibold">Motivo obligatorio<textarea className="mt-1 min-h-24 w-full rounded-lg border border-brand-200 p-3 text-sm" value={motivoRechazo} maxLength={250} onChange={e=>setMotivoRechazo(e.target.value)}/></label>
      <label className="flex gap-2 text-xs"><input type="checkbox" checked={confirmarRechazo} onChange={e=>setConfirmarRechazo(e.target.checked)}/>Confirmo que no existe dinero recibido y solicito cerrar la venta definitivamente.</label></div>
    </Modal>
    <Modal open={reinicio!==null} onClose={()=>{if(!procesando)setReinicio(null);}}
      title="Reiniciar revisión documental" width="max-w-lg"
      description={reinicio?.codigoVenta}
      footer={<>
        <Button variant="secondary" disabled={procesando} onClick={()=>setReinicio(null)}>
          Cancelar
        </Button>
        <Button variant="primary" disabled={procesando||!confirmarReinicio
          ||motivoReinicio.trim().length<10} onClick={()=>void ejecutarReinicio()}>
          Reiniciar con auditoría
        </Button>
      </>}>
      <div className="space-y-4">
        <Alert tone="warning" title="Acción exclusiva de Gerencia">
          Solo se permite cuando ningún comprobante de la venta fue conciliado.
          Se conservan el motivo y los estados anteriores en el historial de auditoría.
          Los contratos, pagos y movimientos históricos no se eliminan.
        </Alert>
        <label className="block text-xs font-semibold text-brand-700">
          Motivo obligatorio (entre 10 y 500 caracteres)
          <textarea className="mt-2 min-h-24 w-full rounded-lg border border-brand-200 p-3 text-sm"
            value={motivoReinicio} maxLength={500} onChange={e=>setMotivoReinicio(e.target.value)}
            placeholder="Justifica por qué se requiere corregir la documentación…"/>
        </label>
        <label className="flex gap-2 text-xs text-brand-700">
          <input type="checkbox" checked={confirmarReinicio}
            onChange={e=>setConfirmarReinicio(e.target.checked)}/>
          He verificado que no existen pagos conciliados y autorizo reiniciar la revisión.
        </label>
      </div>
    </Modal>

    <Modal open={detalleDocumento!==null} onClose={()=>{if(!procesando)setDetalleDocumento(null);}}
      width="max-w-xl"
      title={detalleDocumento?.accion==='CONCILIAR'?'Conciliar abono individual':
        detalleDocumento?.accion==='APROBAR'?'Aprobar y conciliar abono individual':'Observar evidencia'}
      description={detalleDocumento
        ?`${detalleDocumento.venta.codigoVenta} · ${currency(detalleDocumento.desglose.monto)}`
        :undefined}
      footer={<>
        <Button variant="secondary" disabled={procesando}
          onClick={()=>setDetalleDocumento(null)}>Cancelar</Button>
        <Button variant="primary" disabled={procesando||!confirmado||(detalleDocumento?.accion==='OBSERVAR'?motivo.trim().length<10:!detalleDocumento?.venta.idCuentaDeclarada||!detalleDocumento?.venta.fechaOperacionDeclarada||!cuentas?.cuentas.some(c=>c.idCuenta===Number(idCuenta)&&c.tipo===tipoCuentaVenta(detalleDocumento?.venta.metodoPago??'')&&c.idCuenta===detalleDocumento?.venta.idCuentaDeclarada))}
          onClick={()=>void enviarDetalle()}>
          {procesando?'Procesando…':'Confirmar decisión'}
        </Button>
      </>}>
      <div className="space-y-4">
        {detalleDocumento&&detalleDocumento.accion!=='OBSERVAR'?<>
          <Alert tone="warning" title="Esta operación confirmará dinero">
            Verifica el abono individual y su referencia bancaria. Se creará un pago,
            movimiento y voucher solo por este importe. La inicial financiada se imputará
            al plan de este lote, no a otros lotes.
          </Alert>
          <p className="text-xs font-semibold text-brand-800">
            Referencia: {detalleDocumento.desglose.numeroOperacion||'Efectivo'}
          </p>
          <label className="block text-xs font-semibold text-brand-700">
            Cuenta receptora real
            <Select className="mt-1" value={idCuenta} disabled
              onChange={e=>setIdCuenta(e.target.value)}>
              <option value="">Seleccionar cuenta…</option>
              {cuentas?.cuentas.filter(c=>c.tipo===tipoCuentaVenta((seleccion??detalleDocumento?.venta)?.metodoPago??'')&&(!(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada||c.idCuenta===(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada)).map(c=><option key={c.idCuenta} value={c.idCuenta}>
                {c.nombre} · {c.codigo} ({c.tipo})
              </option>)}
            </Select>
          </label>
          <label className="block text-xs font-semibold text-brand-700">
            Fecha efectiva de operación
            <Input className="mt-1" type="date" value={fechaOperacion} readOnly
              max={new Date().toISOString().slice(0,10)}
              onChange={e=>setFechaOperacion(e.target.value)}/>
          </label>
          <label className="block text-xs font-semibold text-brand-700">
            Observaciones
            <Input className="mt-1" value={observaciones} maxLength={300}
              onChange={e=>setObservaciones(e.target.value)}/>
          </label>
        </>:<label className="block text-xs font-semibold text-brand-700">
          Motivo de la observación (mínimo 10 caracteres)
          <textarea className="mt-2 min-h-24 w-full rounded-lg border border-brand-200 p-3 text-sm"
            maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}
            placeholder="Indica el importe, referencia u otro dato a corregir…"/>
        </label>}
        {detalleDocumento?.accion==='OBSERVAR'&&        <label className="block text-xs font-semibold text-brand-700">
          Evidencia de la observación (opcional)
          <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={procesando}
            className="mt-2 block w-full text-xs" onChange={e=>{
              const archivo=e.target.files?.[0]??null;
              if(archivo&&(archivo.size<1||archivo.size>5242880||archivo.name.length>255||!['application/pdf','image/jpeg','image/png','image/webp'].includes(archivo.type))){
                toast.error('Selecciona un PDF o imagen de hasta 5 MB.');e.target.value='';setEvidenciaObservacion(null);return;
              }
              setEvidenciaObservacion(archivo);
            }}/>
          <span className="mt-1 block font-normal text-brand-500">PDF, JPG, PNG o WEBP · máximo 5 MB. No sustituye al comprobante de pago.</span>
        </label>}
        <label className="flex items-start gap-2 rounded-lg bg-brand-50 p-3 text-xs text-brand-700">
          <input type="checkbox" checked={confirmado}
            onChange={e=>setConfirmado(e.target.checked)}/>
          {detalleDocumento?.accion!=='OBSERVAR'
            ?'Confirmo haber cotejado el abono y su referencia en la cuenta bancaria real.'
            :'Confirmo que revisé el comprobante y la decisión que estoy registrando.'}
        </label>
      </div>
    </Modal>

    <Modal open={seleccion!==null} onClose={()=>{if(!procesando)setSeleccion(null);}}
      width="max-w-xl"
      title={accion==='CONCILIAR'?'Confirmar cobro pendiente':accion==='APROBAR'?'Aprobar y conciliar cobro':'Registrar observación'}
      description={seleccion ? `${seleccion.codigoVenta} · ${currency(seleccion.montoPendiente)}` : undefined}
      footer={<>
        <Button variant="secondary" disabled={procesando}
          onClick={()=>{setDetalleVenta(seleccion);setSeleccion(null);}}><ArrowLeftIcon className="mr-1.5 h-4 w-4"/>Volver</Button>
        <Button variant="primary" disabled={procesando||!confirmado||(accion==='OBSERVAR'&&motivo.trim().length<10)||(
          accion!=='OBSERVAR'&&(!seleccion?.idCuentaDeclarada||!seleccion?.fechaOperacionDeclarada||!cuentas?.cuentas.some(c=>c.idCuenta===Number(idCuenta)&&c.tipo===tipoCuentaVenta((seleccion??detalleDocumento?.venta)?.metodoPago??'')&&(!(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada||c.idCuenta===(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada))||!fechaOperacion||(seleccion?.metodoPago!=='Efectivo'&&!referencia.trim()))
        )} onClick={()=>void enviar()}>
          {procesando?'Procesando…':accion==='CONCILIAR'?'Confirmar conciliación':accion==='APROBAR'?'Aprobar y conciliar':'Guardar observación'}
        </Button>
      </>}>
      <div className="space-y-4">
        {accion!=='OBSERVAR'?<>
          {seleccion?.idComprobante&&<Button variant="secondary" icon={EyeIcon} disabled={abriendo===seleccion.idVenta} onClick={()=>void abrirArchivo(seleccion)}>Ver comprobante original</Button>}
          {seleccion?.estadoRevision==='PENDIENTE'&&<Button variant="secondary" icon={AlertTriangleIcon} disabled={procesando} onClick={()=>empezar(seleccion,'OBSERVAR')}>Solicitar subsanación</Button>}
          <Alert tone="warning" title="Confirmación financiera">
            Solo continúa después de cotejar el abono en la cuenta receptora. Los datos originales no se editan. Si difieren, solicita subsanación.
            La operación registrará el movimiento y, para financiación, imputará la inicial.
          </Alert>
          {(!seleccion?.idCuentaDeclarada||!seleccion?.fechaOperacionDeclarada)&&<Alert tone="warning" title="Datos históricos incompletos">Esta venta no tiene todos los datos originales. No se puede aprobar hasta que Comercial los regularice.</Alert>}
          <label className="block text-xs font-semibold text-brand-700">Cuenta receptora declarada *
            <Select className="mt-1" value={idCuenta} disabled onChange={e=>setIdCuenta(e.target.value)}>
              <option value="">Seleccionar cuenta…</option>
              {cuentas?.cuentas.filter(c=>c.tipo===tipoCuentaVenta((seleccion??detalleDocumento?.venta)?.metodoPago??'')&&(!(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada||c.idCuenta===(seleccion??detalleDocumento?.venta)?.idCuentaDeclarada)).map(c=><option value={c.idCuenta} key={c.idCuenta}>
                {c.nombre} · {c.codigo} ({c.tipo})
              </option>)}
            </Select>
          </label>
          <label className="block text-xs font-semibold text-brand-700">Fecha real de operación *
            <Input className="mt-1" type="date" max={new Date().toISOString().slice(0,10)}
              value={fechaOperacion} readOnly onChange={e=>setFechaOperacion(e.target.value)}/>
          </label>
          {seleccion?.metodoPago!=='Efectivo'&&<label className="block text-xs font-semibold text-brand-700">Referencia bancaria verificada *
            <Input className="mt-1" value={referencia} maxLength={100} readOnly
              onChange={e=>setReferencia(e.target.value)}/>
          </label>}
          <label className="block text-xs font-semibold text-brand-700">Observaciones
            <Input className="mt-1" value={observaciones} maxLength={300}
              onChange={e=>setObservaciones(e.target.value)}/>
          </label>
        </>:<label className="block text-xs font-semibold text-brand-700">
          Motivo de la observación (10 caracteres como mínimo)
          <textarea className="mt-2 min-h-24 w-full rounded-lg border border-brand-200 p-3 text-sm text-brand-900"
            value={motivo} maxLength={500} onChange={e=>setMotivo(e.target.value)}
            placeholder="Explica qué debe corregirse o verificarse…"/>
          <span className="mt-1 block text-brand-500">El cobro seguirá pendiente. No se anulará dinero ni contrato.</span>
        </label>}
        {accion==='OBSERVAR'&&        <label className="block text-xs font-semibold text-brand-700">
          Evidencia de la observación (opcional)
          <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={procesando}
            className="mt-2 block w-full text-xs" onChange={e=>{
              const archivo=e.target.files?.[0]??null;
              if(archivo&&(archivo.size<1||archivo.size>5242880||archivo.name.length>255||!['application/pdf','image/jpeg','image/png','image/webp'].includes(archivo.type))){
                toast.error('Selecciona un PDF o imagen de hasta 5 MB.');e.target.value='';setEvidenciaObservacion(null);return;
              }
              setEvidenciaObservacion(archivo);
            }}/>
          <span className="mt-1 block font-normal text-brand-500">PDF, JPG, PNG o WEBP · máximo 5 MB. No sustituye al comprobante de pago.</span>
        </label>}
        <label className="flex items-start gap-2 rounded-lg border border-brand-100 bg-brand-50 p-3 text-xs text-brand-800">
          <input type="checkbox" checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} />
          {accion!=='OBSERVAR'
            ? 'Confirmo que revisé el comprobante, su importe y la recepción real del dinero en la cuenta seleccionada.'
            : 'Confirmo el motivo de la observación y solicito su revisión sin reconocer dinero.'}
        </label>
      </div>
    </Modal>
  </div>;
}
