import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth } from '../contexts/AuthContext';
import { anulacionesBackend, type SolicitudAnulacion } from '../services/anulacionesBackend';
import { crmBackend } from '../services/crmBackend';
import { notificationFromFinancialAlert, type Notification } from '../data/notifications';

const REFRESH_MS = 90_000;
const PAGINA_TAMANO = 100;
const seenKey = (userId: string) => `sgi_financial_alerts_seen_v1:${userId}`;

function readSeen(userId: string): string[] {
  try {
    const saved: unknown = JSON.parse(localStorage.getItem(seenKey(userId)) ?? '[]');
    return Array.isArray(saved)
      ? saved.filter((x): x is string =>
          typeof x === 'string' && /^(?:cuota:\d+:CUOTA_(?:VENCIDA|PROXIMA)|reserva:\d+|anulacion:\d+:\d+:[A-Z_]+)$/.test(x)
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
  const puedeFinanzas=can('financing.view') && can('sales.view');
  const puedeComercial=can('sales.view');
  const gerente=can('annulments.view')&&can('annulments.approve');
  const revisorFinanzas=can('annulments.view')&&can('annulments.review_finance')&&!can('annulments.approve')&&!can('annulments.reject');
  const revisorLegal=can('annulments.view')&&can('annulments.review_legal')&&!can('annulments.approve')&&!can('annulments.reject');
  const autorizado=puedeFinanzas || puedeComercial || gerente || revisorFinanzas || revisorLegal;
  const [notifications,setNotifications]=useState<Notification[]>([]);
  const [seen,setSeen]=useState<string[]>(()=>readSeen(user.id));
  const [loading,setLoading]=useState(false);
  const [error,setError]=useState<string | null>(null);
  const requestId=useRef(0);

  const refresh=useCallback(async ()=>{
    if(!autorizado){setNotifications([]);return;}
    const current=++requestId.current;
    setLoading(true);
    setError(null);
    try {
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
        time:new Date(aviso.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'}),
        module:'sales',to:aviso.ruta==='/ventas?tab=cambios-reserva'?aviso.ruta:'/ventas',tone:'warning'
      });
      // Solo expedientes autorizados por el backend y con acciones de este rol.
      const estados=[...(revisorFinanzas?['PENDIENTE_FINANZAS']:[]),...(revisorLegal?['PENDIENTE_LEGAL']:[]),...(gerente?['SOLICITADA','EN_REVISION','PENDIENTE_LEGAL']:[]),...((gerente||revisorFinanzas||revisorLegal)?['REGULARIZACION']:[])];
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
        }else if(gerente&&['SOLICITADA','EN_REVISION'].includes(s.estado)){
          paso='GERENCIA';title=s.estado==='SOLICITADA'?'Nueva solicitud de anulación':'Anulación pendiente de aprobación';description=s.estado==='SOLICITADA'?'Revisa la clasificación y decide o deriva.':'Revisa los dictámenes y aprueba, observa o rechaza.';importance='Acción requerida';
        }else if((s.estado==='APROBADA'||(s.estado==='EJECUTADA'&&s.categoriaMotivo==='PLAZO_VENCIDO'))&&!z?.cerrada){
          if(!l?.vigente&&s.estado==='EJECUTADA'&&revisorFinanzas&&!z?.autorizada){paso='PROPONER';title='Liquidación de separación vencida';description='Concilia los ingresos y propone la liquidación.';}
          else if(!l?.vigente&&s.estado==='APROBADA'&&gerente){paso='CIERRE_SIMPLE';title='Anulación aprobada';description='Comprueba si procede la ejecución o si requiere regularización.';importance='Acción requerida';}
          else if(l?.vigente&&!z?.legal&&gerente){paso='DOCUMENTOS_CIERRE';title='Documentación de cierre pendiente';description=s.tipoOperacion==='SEPARACION'&&!s.requiereRevisionLegal?'Adjunta y acredita el sustento de cierre comercial.':'Adjunta el sustento de cierre para revisión jurídica.';importance='Acción requerida';}
          else if(l?.vigente&&!z?.legal&&revisorLegal&&(s.tipoOperacion!=='SEPARACION'||s.requiereRevisionLegal)&&s.idUsuarioSolicitante!==Number(user.id)){paso='ACREDITAR';title='Sustento jurídico de cierre';description='Verifica la documentación y acredita la resolución.';}
          else if(z?.legal&&z.vigente&&!z.autorizada&&gerente){paso='AUTORIZAR';title=Number(l?.devolucion??0)>0?'Devolución por autorizar':'Liquidación por autorizar';description='Revisa el importe y registra tu decisión.';importance='Acción requerida';}
          else if(z?.autorizada&&z.vigente&&!z.liquidada&&revisorFinanzas&&s.idUsuarioSolicitante!==Number(user.id)){paso='LIQUIDAR';title='Liquidación autorizada';description='Acredita el egreso real si corresponde.';importance='Acción requerida';}
          else if(z?.liquidada&&z.vigente&&gerente){paso='CERRAR';title='Anulación lista para cierre';description='Verifica los respaldos y ejecuta el cierre.';importance='Acción requerida';}
        }
        if(!paso)continue;
        const codigo='ANU-'+String(s.idSolicitud).padStart(6,'0');
        const urgente=s.categoriaMotivo==='MORA_TRES_CUOTAS';
        unique.set('anulacion:'+s.idSolicitud+':'+s.version+':'+paso,{
          id:'anulacion:'+s.idSolicitud+':'+s.version+':'+paso,title,description:codigo+' · '+s.codigoOperacion+' · '+description,
          time:'Expediente activo',module:'annulments',to:'/anulaciones?expediente='+s.idSolicitud,
          importance:urgente?'Urgente':importance,tone:urgente?'danger':importance==='Acción requerida'?'warning':'info'
        });
      }
      const active=[...unique.values()].sort((a,b)=>Number(b.module==='annulments')-Number(a.module==='annulments')||Number(b.tone==='danger')-Number(a.tone==='danger'));
      setNotifications(active);
      // Si una cuota fue pagada o dejó de estar en alerta, eliminar el acuse
      // anterior para que un eventual nuevo vencimiento vuelva a ser "nuevo".
      setSeen(previous=>{
        const valid=new Set(active.map(n=>n.id));
        const next=previous.filter(id=>valid.has(id));
        saveSeen(user.id,next);
        return next;
      });
    }catch(cause){
      if(current===requestId.current) {
        setError(cause instanceof Error?cause.message:'No fue posible consultar las alertas.');
      }
    }finally{
      if(current===requestId.current)setLoading(false);
    }
  },[autorizado,puedeFinanzas,puedeComercial,gerente,revisorFinanzas,revisorLegal,user.id]);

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
  },[user.id]);

  const seenSet=useMemo(()=>new Set(seen),[seen]);
  const unreadCount=notifications.filter(n=>!seenSet.has(n.id)).length;
  const ordered=useMemo(()=>[
    ...notifications.filter(n=>!seenSet.has(n.id)),
    ...notifications.filter(n=>seenSet.has(n.id))
  ],[notifications,seenSet]);

  return {
    autorizado,notifications:ordered,unreadCount,loading,error,
    refresh,markSeen,seenSet
  };
}
