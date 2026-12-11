import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth } from '../contexts/AuthContext';
import { anulacionesBackend, type SolicitudAnulacion } from '../services/anulacionesBackend';
import { coreApi } from '../lib/apiClient';
import { crmBackend } from '../services/crmBackend';
import { notificationFromFinancialAlert, type Notification } from '../data/notifications';

const REFRESH_MS = 30_000;
const PAGINA_TAMANO = 100;
const seenKey = (userId: string) => `sgi_financial_alerts_seen_v1:${userId}`;

function readSeen(userId: string): string[] {
  try {
    const saved: unknown = JSON.parse(localStorage.getItem(seenKey(userId)) ?? '[]');
    return Array.isArray(saved)
      ? saved.filter((x): x is string =>
          typeof x === 'string' && /^[A-Za-z0-9_:-]{1,150}$/.test(x)
        ).slice(-10000)
      : [];
  } catch { return []; }
}

/** Solo guarda claves anónimas de eventos, nunca datos personales ni importes. */
function saveSeen(userId: string, seen: string[]) {
  try { localStorage.setItem(seenKey(userId), JSON.stringify(seen.slice(-10000))); }
  catch { /* LocalStorage deshabilitado: el aviso permanece visible mientras dure la sesión. */ }
}

/**
 * Campana de alertas financieras.
 * Consulta Core con el JWT del usuario; los filtros de cartera se validan en SQL.
 * No presenta los 7 avisos históricos de ejemplo, ni anuncia cuotas ya pagadas.
 */
export function useFinanceAlertsBell() {
  const {user,can}=useAuth();
  const puedeFinanzas=can('financing.view') && (can('sales.view') || can('finance.view'));
  const puedeComercial=can('crm.view')||can('sales.view')||(can('finance.view')&&can('finance.edit'));
  const gerente=can('annulments.view')&&can('annulments.approve');
  const revisorFinanzas=can('annulments.view')&&can('annulments.review_finance')&&!can('annulments.approve')&&!can('annulments.reject');
  const revisorLegal=can('annulments.view')&&can('annulments.review_legal')&&!can('annulments.approve')&&!can('annulments.reject');
  const solicitante=can('annulments.view');
  const puedeAsesores=can('advisors.labor_configure')||can('advisors.commercial_configure')||(can('finance.view')&&can('finance.edit'));
  const autorizado=puedeAsesores||puedeFinanzas || puedeComercial || gerente || revisorFinanzas || revisorLegal || solicitante;
  const [notifications,setNotifications]=useState<Notification[]>([]);
  const [seen,setSeen]=useState<string[]>(()=>readSeen(user.id));
  const [loading,setLoading]=useState(false);
  const [error,setError]=useState<string | null>(null);
  const requestId=useRef(0);
  const lecturasServidor=useRef(new Set<string>());
  const sincronizar=useCallback(async(ids:string[])=>{
    const pendientes=ids.filter(id=>!lecturasServidor.current.has(id));
    for(let i=0;i<pendientes.length;i+=500){
      const lote=pendientes.slice(i,i+500);
      await coreApi.post('/crm/avisos-lecturas',{ids:lote});
      lote.forEach(id=>lecturasServidor.current.add(id));
    }
  },[]);

  const refresh=useCallback(async ()=>{
    if(!autorizado){setNotifications([]);return;}
    const current=++requestId.current;
    setLoading(true);
    setError(null);
    try {
      try {
        const remoto=await coreApi.get<{ids:string[]}>('/crm/avisos-lecturas',{cache:'no-store'});
        if(current!==requestId.current)return;
        lecturasServidor.current=new Set(remoto.ids);
        const local=readSeen(user.id);
        setSeen(prev=>{const next=[...new Set([...remoto.ids,...local,...prev])].slice(-10000);saveSeen(user.id,next);return next;});
        await sincronizar(local);
      }catch(cause){if(current!==requestId.current)return;setError('No fue posible sincronizar las lecturas; se conservan en este dispositivo.');}
      const avisos=puedeComercial ? await crmBackend.avisosComerciales() : {items:[]};
      const first=puedeFinanzas ? await crmBackend.listarAlertasCuotas({
        tipo:'TODAS',pagina:1,tamano:PAGINA_TAMANO
      }) : {items:[],paginas:0};
      const all=[...first.items];
      // Leer todas las páginas para que una cuota nueva no quede oculta en la campana.
      // Limitar a 4 consultas concurrentes para no saturar Core Service.
      for(let start=2;start<=first.paginas;start+=4) {
        const pages=Array.from({length:Math.min(4,first.paginas-start+1)},
          (_,i)=>start+i);
        const results=await Promise.all(pages.map(pagina=>
          crmBackend.listarAlertasCuotas({tipo:'TODAS',pagina,tamano:PAGINA_TAMANO})
        ));
        if(current!==requestId.current)return;
        for(const result of results)all.push(...result.items);
      }
      if(current!==requestId.current)return;
      const unique=new Map<string,Notification>();
      for(const alert of all){
        const notification=notificationFromFinancialAlert(alert);
        unique.set(notification.id,notification);
      }
      for(const aviso of avisos.items) unique.set(aviso.id,{
        id:aviso.id,title:aviso.titulo,description:aviso.mensaje,
        timestamp:Date.parse(aviso.fecha),
        time:new Date(aviso.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'}),
        module:aviso.ruta?.startsWith('/crm')?'crm':'sales',to:aviso.ruta==='/crm'||aviso.ruta==='/crm?tab=retrocesos'?aviso.ruta:aviso.ruta&&(/^(?:\/ventas(?:\?tab=cambios-reserva|\?tab=subsanaciones&operacion=(?:VENTA|SEPARACION)-\d+)?|\/finanzas(?:\?tab=ingresos&subtab=(?:cuotas&voucher=\d+&codigo=[A-Z0-9-]+|ventas&venta=\d+&codigo=[A-Z0-9-]+|amortizaciones&solicitud=[0-9a-f-]{36}))?|\/crm\?comprador=[A-Z0-9-]+|\/financiamiento|\/plano|\/anulaciones\?expediente=\d+)$/.test(aviso.ruta))?aviso.ruta:'/ventas',tone:(aviso.id.startsWith('lote-liberado:')||aviso.id.startsWith('lote-rechazo:'))?'info':'warning'
      });
      // Solo expedientes autorizados por el backend y con acciones de este rol.
      const estados=[...(revisorFinanzas?['PENDIENTE_FINANZAS']:[]),...(revisorLegal?['PENDIENTE_LEGAL']:[]),...(gerente?['SOLICITADA','EN_REVISION','PENDIENTE_LEGAL']:[]),...((gerente||revisorFinanzas||revisorLegal)?['REGULARIZACION']:[]),...(solicitante?['EJECUTADA','RECHAZADA']:[])];
      const casos:SolicitudAnulacion[]=[];
      for(const estado of new Set(estados)){
        const primera=await anulacionesBackend.listar({estado,pagina:1,tamano:100});
        casos.push(...primera.items);
        for(let pagina=2;pagina<=primera.paginas;pagina++){
          if(current!==requestId.current)return;
          const siguiente=await anulacionesBackend.listar({estado,pagina,tamano:100});
          casos.push(...siguiente.items);
        }
      }
      if(current!==requestId.current)return;
      for(const s of casos){
        const z=s.regularizacion,l=s.liquidacion;
        let paso='',title='',description='',importance:Notification['importance']='Evaluación';
        if(s.estado==='PENDIENTE_FINANZAS'&&revisorFinanzas&&s.idUsuarioSolicitante!==Number(user.id)){
          paso='FINANZAS';title='Anulación en evaluación financiera';description='Verifica los cobros y envía la evaluación.';
        }else if(s.estado==='PENDIENTE_LEGAL'&&revisorLegal&&s.idUsuarioSolicitante!==Number(user.id)){
          paso='LEGAL';title='Anulación en revisión legal';description='Revisa el expediente y emite el dictamen.';
        }else if(gerente&&s.estado==='PENDIENTE_LEGAL'){
          paso='DOCUMENTOS_LEGAL';title='Expediente en revisión legal';description='Comprueba que Legal disponga de los documentos necesarios.';importance='Acción requerida';
        }else if(gerente&&['SOLICITADA','EN_REVISION','APROBADA'].includes(s.estado)){
          paso='GERENCIA';title=s.estado==='SOLICITADA'&&(s.requiereRevisionFinanciera||s.requiereRevisionLegal)?'Nueva solicitud de anulación':'Anulación pendiente de aprobación y cierre';description=s.estado==='SOLICITADA'&&(s.requiereRevisionFinanciera||s.requiereRevisionLegal)?'Revisa la clasificación y deriva.':'Revisa los dictámenes y documentos, autoriza la liquidación y ejecuta el cierre.';importance='Acción requerida';
        }else if(s.estado==='EJECUTADA'&&s.categoriaMotivo==='PLAZO_VENCIDO'&&!z?.cerrada){
          if(!l?.vigente&&revisorFinanzas&&!z?.autorizada){paso='PROPONER';title='Liquidación de separación vencida';description='Concilia los ingresos y propone la liquidación.';}
          else if(l?.vigente&&gerente){paso='GERENCIA';title='Liquidación pendiente de aprobación y cierre';description='Revisa la propuesta y registra la decisión definitiva.';importance='Acción requerida';}
        }
        if(!paso&&solicitante&&s.idUsuarioSolicitante===Number(user.id)&&['EJECUTADA','RECHAZADA'].includes(s.estado)){
          const fecha=s.estado==='EJECUTADA'?s.fechaEjecucion:s.fechaDecision;
          if(fecha&&Date.now()-Date.parse(fecha)<=30*24*60*60*1000){paso='RESULTADO';title=s.estado==='EJECUTADA'?'Anulación ejecutada':'Anulación rechazada';description='Consulta la decisión y el historial del expediente.';}
        }
        if(!paso)continue;
        const codigo='ANU-'+String(s.idSolicitud).padStart(6,'0');
        const urgente=s.categoriaMotivo==='MORA_TRES_CUOTAS';
        unique.set('anulacion:'+s.idSolicitud+':'+s.version+':'+paso,{
          id:'anulacion:'+s.idSolicitud+':'+s.version+':'+paso,title,description:codigo+' · '+s.codigoOperacion+' · '+description,
          timestamp:Date.parse(s.fechaEjecucion??s.fechaDecision??s.fechaSolicitud),time:new Date(s.fechaEjecucion??s.fechaDecision??s.fechaSolicitud).toLocaleString('es-PE',{timeZone:'America/Lima'}),module:'annulments',to:'/anulaciones?expediente='+s.idSolicitud,
          importance:urgente?'Urgente':importance,tone:urgente?'danger':importance==='Acción requerida'?'warning':'info'
        });
      }
      if(puedeAsesores){
        try {
          const avisosAsesores=await coreApi.get<Notification[]>('/crm/asesores-fundamentos/avisos',{cache:'no-store'});
          if(current!==requestId.current)return;
          for(const aviso of avisosAsesores)if(/^asesor:[a-z]+:\d+:[A-Z_0-9]+$/.test(aviso.id)&&/^\/(?:asesores\?tab=(?:liquidaciones|recuperaciones|asistencia|quincenas)|finanzas\?tab=asesores)$/.test(aviso.to))unique.set(aviso.id,aviso);
        } catch(cause){if(current!==requestId.current)return;setError(cause instanceof Error?cause.message:'No se pudieron consultar los avisos de asesores.');}
      }
      const active=[...unique.values()].sort((a,b)=>(Number.isFinite(b.timestamp)?b.timestamp!:0)-(Number.isFinite(a.timestamp)?a.timestamp!:0)||a.id.localeCompare(b.id));
      setNotifications(active);
      // Una ausencia temporal del resultado no invalida una lectura anterior.
    }catch(cause){
      if(current===requestId.current) {
        setError(cause instanceof Error?cause.message:'No fue posible consultar las alertas.');
      }
    }finally{
      if(current===requestId.current)setLoading(false);
    }
  },[autorizado,puedeAsesores,puedeFinanzas,puedeComercial,gerente,revisorFinanzas,revisorLegal,solicitante,user.id,sincronizar]);

  useEffect(()=>{
    if(!autorizado)return;
    void refresh();
    const interval=window.setInterval(()=>{
      if(document.visibilityState==='visible')void refresh();
    },REFRESH_MS);
    const onFocus=()=>void refresh();
    const onVisibility=()=>{if(document.visibilityState==='visible')void refresh();};
    const onInternalRefresh=()=>void refresh();
    window.addEventListener('focus',onFocus);
    window.addEventListener('sgi:financiamiento-alertas-actualizadas',onInternalRefresh);
    document.addEventListener('visibilitychange',onVisibility);
    return ()=>{
      requestId.current++;
      window.clearInterval(interval);
      window.removeEventListener('focus',onFocus);
      window.removeEventListener('sgi:financiamiento-alertas-actualizadas',onInternalRefresh);
      document.removeEventListener('visibilitychange',onVisibility);
    };
  },[autorizado,refresh]);

  const markSeen=useCallback((ids:string[])=>{
    setSeen(previous=>{
      const next=[...new Set([...previous,...ids])].slice(-10000);
      saveSeen(user.id,next);
      return next;
    });
    void sincronizar(ids).catch(()=>setError('La lectura quedó guardada en este dispositivo; se sincronizará al actualizar.'));
  },[user.id,sincronizar]);

  const seenSet=useMemo(()=>new Set(seen),[seen]);
  const unreadCount=notifications.filter(n=>!seenSet.has(n.id)).length;
  const ordered=useMemo(()=>notifications.filter(n=>!seenSet.has(n.id)),[notifications,seenSet]);

  return {
    autorizado,notifications:ordered,unreadCount,loading,error,
    refresh,markSeen,seenSet
  };
}
