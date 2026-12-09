import {useEffect,useState,type FormEvent} from 'react';
import {Wallet,Receipt,Landmark,RefreshCw,Download,ShieldCheck} from 'lucide-react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
import {useAuth} from '../../contexts/AuthContext';
import {commercialMutation,type CommercialAction} from '../../services/commercialMfaService';

type Cuenta={id:number;nombre:string;idMoneda:number;moneda:string;egresos:boolean;ingresos:boolean};
type Liq={id:number;asesor:string;periodo:string;hasta:string;idMoneda:number;moneda:string;total:number;estado:string;sueldo:number;comisiones:number;bonos:number;descuentos:number;pendiente:boolean};
type Rec={id:number;asesor:string;codigo:string;idMoneda:number;moneda:string;autorizado:number;cobrado:number;reservado:number;disponible:number};
type Operacion={id:number;tipo:'LIQUIDACION'|'RECUPERACION';origen:number;asesor:string;cuenta:string;moneda:string;monto:number;fecha:string;referencia:string;estado:string;registro:string;decision:string|null;sustento:string|null;evidencia:string};
type Datos={cuentas:Cuenta[];liquidaciones:Liq[];recuperaciones:Rec[];operaciones:Operacion[]};
type Destino={tipo:'LIQUIDACION'|'RECUPERACION';id:number;asesor:string;idMoneda:number;moneda:string;monto:number};
const ruta='/crm/asesores-fundamentos/finanzas';
const hoy=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const money=(n:number,c:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:c}).format(Number(n));
const fecha=(s:string)=>s.split('-').reverse().join('/');
const campo='mt-1 w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
const estados:Record<string,string>={APROBADA:'Pendiente de desembolso',OBSERVADA:'Observada · bloqueada',PAGADA:'Pagada',LIQUIDADA_SIN_PAGO:'Cerrada sin pago',PENDIENTE:'Por confirmar',CONFIRMADO:'Confirmado',RECHAZADO:'Rechazado'};
const b64=(f:File)=>new Promise<string>((resolve,reject)=>{const r=new FileReader();r.onerror=()=>reject(new Error('No se pudo leer el archivo.'));r.onload=()=>{if(typeof r.result!=='string'||!r.result.includes(','))reject(new Error('Archivo inválido.'));else resolve(r.result.split(',')[1]);};r.readAsDataURL(f);});
export async function descargarVoucherAsesor(id:number,nombre:string){
 const b=await coreApi.getBlob(ruta+'/evidencia/'+id);const url=URL.createObjectURL(b);const a=document.createElement('a');a.href=url;a.download=nombre.replace(/[^a-zA-Z0-9._-]/g,'_').slice(0,180)||'comprobante';document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
}
function Registro({destino,cuentas,onCancelar,onGuardado}:{destino:Destino;cuentas:Cuenta[];onCancelar:()=>void;onGuardado:()=>void}){
 const validas=cuentas.filter(c=>c.nombre!=='SGI-Monolithe - Banco DEMO'&&c.idMoneda===destino.idMoneda&&(destino.tipo==='LIQUIDACION'?c.egresos:c.ingresos));
 const [cuenta,setCuenta]=useState(String(validas[0]?.id??'')),[monto,setMonto]=useState(String(destino.monto)),[dia,setDia]=useState(hoy),[referencia,setReferencia]=useState(''),[motivo,setMotivo]=useState(''),[archivo,setArchivo]=useState<File|null>(null),[confirma,setConfirma]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState('');
 async function guardar(e:FormEvent){e.preventDefault();if(busy||!archivo||!confirma)return;setBusy(true);setError('');try{
 if(!['application/pdf','image/jpeg','image/png'].includes(archivo.type)||archivo.size<8||archivo.size>1048576)throw new Error('Adjunta PDF, JPG o PNG de hasta 1 MB.');
 const ev=await coreApi.post<{id:string;huella:string}>(ruta+'/evidencia',{tipo:destino.tipo,origen:destino.id,nombre:archivo.name,mime:archivo.type,base64:await b64(archivo)});
 await commercialMutation(0,'ASESOR_FIN_REGISTRAR',ruta+'/registrar','POST',{tipo:destino.tipo,origen:destino.id,idCuenta:Number(cuenta),fecha:dia,referencia:referencia.trim(),monto,idEvidencia:ev.id,huella:ev.huella,motivo:motivo.trim()});onGuardado();
 }catch(e){setError(e instanceof Error?e.message:'No se pudo registrar.');}finally{setBusy(false);}}
 return <form onSubmit={guardar} className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/40 p-4">
 <h3 className="font-semibold">{destino.tipo==='LIQUIDACION'?'Registrar desembolso':'Registrar recuperación'} · {destino.asesor}</h3>
 <p className="text-xs text-brand-600">Registra una operación bancaria efectuada y comprobable. SIGI no ejecuta transferencias. Otra persona autorizada deberá confirmarla.</p>
 {!validas.length&&<p role="alert" className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800">No hay cuentas autorizadas para esta operación y moneda.</p>}
 <fieldset disabled={busy} className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Cuenta financiera<select className={campo} required value={cuenta} onChange={e=>{setCuenta(e.target.value);setConfirma(false);}}><option value="">Selecciona una cuenta</option>{validas.map(c=><option key={c.id} value={c.id}>{c.nombre} · {c.moneda}</option>)}</select></label>
 <label className="text-xs font-medium">Importe ({destino.moneda})<input className={campo} type="number" min="0.01" max={destino.monto} step="0.01" readOnly={destino.tipo==='LIQUIDACION'} required value={monto} onChange={e=>{setMonto(e.target.value);setConfirma(false);}}/></label>
 <label className="text-xs font-medium">Fecha efectiva de operación<input className={campo} type="date" required max={hoy()} value={dia} onChange={e=>{setDia(e.target.value);setConfirma(false);}}/></label>
 <label className="text-xs font-medium">Número de operación<input className={campo} required minLength={3} maxLength={100} value={referencia} onChange={e=>{setReferencia(e.target.value);setConfirma(false);}}/></label>
 <label className="text-xs font-medium sm:col-span-2">Voucher de pago o cobro · PDF, JPG, PNG (máx. 1 MB)<input className={campo} type="file" accept="application/pdf,image/jpeg,image/png" required onChange={e=>{setArchivo(e.target.files?.[0]??null);setConfirma(false);}}/></label>
 <label className="text-xs font-medium sm:col-span-2">Sustento de registro<textarea className={campo} required minLength={20} maxLength={500} value={motivo} onChange={e=>{setMotivo(e.target.value);setConfirma(false);}}/></label>
 <label className="flex items-start gap-2 text-sm sm:col-span-2"><input type="checkbox" checked={confirma} onChange={e=>setConfirma(e.target.checked)}/><span>Verifiqué la identidad del asesor, cuenta, moneda, referencia e importe de la operación.</span></label></fieldset>
 {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
 <div className="flex gap-2"><Button variant="primary" type="submit" disabled={busy||!confirma||!archivo||!cuenta||Number(monto)<=0||Number(monto)>destino.monto}>{busy?'Procesando…':'Registrar con MFA'}</Button><Button type="button" disabled={busy} onClick={onCancelar}>Cancelar</Button></div>
 </form>;
}
function Decision({operacion,cuenta,onCancelar,onGuardado}:{operacion?:Operacion;cuenta?:Cuenta;onCancelar:()=>void;onGuardado:()=>void}){
 const [accion,setAccion]=useState<'CONFIRMAR'|'RECHAZAR'>('CONFIRMAR'),[motivo,setMotivo]=useState(''),[confirma,setConfirma]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState('');
 async function guardar(e:FormEvent){e.preventDefault();if(busy||!confirma)return;setBusy(true);setError('');try{
 let action:CommercialAction,body:Record<string,unknown>,path:string;
 if(cuenta){action='ASESOR_FIN_CUENTA';path='/cuenta';body={idCuenta:cuenta.id,habilitar:!cuenta.egresos,motivo:motivo.trim()};}
 else if(operacion){action=accion==='CONFIRMAR'?'ASESOR_FIN_CONFIRMAR':'ASESOR_FIN_RECHAZAR';path='/decidir';body={id:operacion.id,accion,motivo:motivo.trim()};}
 else throw new Error('Operación no disponible.');
 await commercialMutation(0,action,ruta+path,'POST',body);onGuardado();
 }catch(e){setError(e instanceof Error?e.message:'No se pudo completar.');}finally{setBusy(false);}}
 return <form onSubmit={guardar} className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/40 p-4"><h3 className="flex items-center gap-2 font-semibold"><ShieldCheck className="h-5 w-5"/>{cuenta?(cuenta.egresos?'Deshabilitar':'Habilitar')+' egresos · '+cuenta.nombre:'Resolver ASE-FIN-'+operacion?.id}</h3>
 <fieldset disabled={busy} className="space-y-3">{operacion&&<><p className="text-sm font-semibold">{operacion.asesor} · {money(operacion.monto,operacion.moneda)} · {operacion.referencia}</p><label className="block text-xs font-medium">Decisión<select className={campo} value={accion} onChange={e=>{setAccion(e.target.value as typeof accion);setConfirma(false);}}><option value="CONFIRMAR">Confirmar operación acreditada</option><option value="RECHAZAR">Rechazar registro no acreditado</option></select></label><p className="text-xs text-brand-600">{accion==='CONFIRMAR'?'El movimiento será confirmado en Finanzas. La liquidación y sus comisiones se marcarán pagadas si corresponde.':'Solo rechaza un registro que no represente dinero efectivamente desembolsado o cobrado. No revierte una transferencia bancaria.'}</p></>}
 {cuenta&&<p className="text-sm text-brand-600">No altera los permisos de ingreso. Autorizar una cuenta no ejecuta pagos.</p>}
 <label className="block text-xs font-medium">Sustento ({cuenta?10:20} caracteres como mínimo)<textarea className={campo} minLength={cuenta?10:20} maxLength={500} required value={motivo} onChange={e=>{setMotivo(e.target.value);setConfirma(false);}}/></label><label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={confirma} onChange={e=>setConfirma(e.target.checked)}/><span>Confirmo que revisé la documentación y la decisión es correcta.</span></label></fieldset>
 {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}<div className="flex gap-2"><Button type="submit" variant="primary" disabled={busy||!confirma||motivo.trim().length<(cuenta?10:20)}>{busy?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" disabled={busy} onClick={onCancelar}>Cancelar</Button></div></form>;
}
export function AsesoresFinanzasPanel({onCambio}:{onCambio:()=>void}){
 const {can}=useAuth();const crear=can('finance.create'),editar=can('finance.edit');
 const [datos,setDatos]=useState<Datos|null>(null),[rev,setRev]=useState(0),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[destino,setDestino]=useState<Destino|null>(null),[resolver,setResolver]=useState<Operacion|undefined>(),[filtro,setFiltro]=useState('TODAS'),[lectura,setLectura]=useState(false);
 const bloqueado=!!destino||!!resolver;
 useEffect(()=>{const a=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(ruta,{cache:'no-store',signal:a.signal}).then(r=>{if(!a.signal.aborted)setDatos(r);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar.');});return()=>a.abort();},[rev]);
 const cerrar=()=>{setDestino(null);setResolver(undefined);};
 const guardar=()=>{cerrar();setMensaje('Operación registrada correctamente. Consulta su estado en el historial.');setRev(n=>n+1);onCambio();};
 async function descargar(o:Operacion){if(lectura)return;setLectura(true);try{await descargarVoucherAsesor(o.id,o.evidencia);}catch(e){setError(e instanceof Error?e.message:'No se pudo descargar.');}finally{setLectura(false);}}
 const habilitadas=datos?.cuentas.filter(c=>c.egresos&&c.nombre!=='SGI-Monolithe - Banco DEMO')??[];
 return <div className="space-y-4">
 <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold"><Wallet className="h-5 w-5"/>Desembolsos de asesores</h2><p className="mt-1 text-sm text-brand-600">Control de obligaciones aprobadas y operaciones financieras acreditadas. No ejecuta transferencias.</p></div><Button icon={RefreshCw} disabled={bloqueado} onClick={()=>{setRev(n=>n+1);onCambio();}}>Actualizar</Button></div>
 {mensaje&&<p role="status" className="mt-3 rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
 {error&&<p role="alert" className="mt-3 rounded-lg bg-rose-50 p-3 text-sm text-rose-700">{error}</p>}
 {!datos&&!error&&<p className="mt-3 text-sm text-brand-500">Consultando…</p>}
 {datos&&<><div className="mt-4 grid gap-2 sm:grid-cols-3">{[['Liquidaciones pendientes',datos.liquidaciones.filter(l=>l.estado==='APROBADA'&&!l.pendiente).length],['Registros por confirmar',datos.operaciones.filter(o=>o.estado==='PENDIENTE').length],['Liquidaciones pagadas',datos.liquidaciones.filter(l=>l.estado==='PAGADA').length]].map(([k,v])=><div key={String(k)} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-600">{k}</p><p className="text-xl font-semibold">{v}</p></div>)}</div>
 {!habilitadas.length&&<div className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900">No existen cuentas habilitadas para egresos. Gerencia debe autorizar una cuenta de salida antes de registrar desembolsos.</div>}</>}
 {destino&&datos&&<Registro key={destino.tipo+destino.id} destino={destino} cuentas={datos.cuentas} onCancelar={cerrar} onGuardado={guardar}/>}
 {resolver&&<Decision key={'o'+resolver.id} operacion={resolver} onCancelar={cerrar} onGuardado={guardar}/>}
 </Card>
 {datos&&<><Card className="p-5"><h2 className="font-semibold">Liquidaciones aprobadas</h2>{!datos.liquidaciones.length?<p className="mt-3 rounded-lg border border-brand-100 p-6 text-center text-sm text-brand-500">Sin liquidaciones aprobadas para Finanzas.</p>:<div className="mt-3 space-y-2">{datos.liquidaciones.map(l=><div key={l.id} className="rounded-xl border border-brand-100 p-4"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">LIQ-{l.id} · {l.asesor}</p><p className="text-xs text-brand-600">{fecha(l.periodo)} — {fecha(l.hasta)} · {l.pendiente?'Registro pendiente de confirmación':estados[l.estado]??l.estado}</p></div><p className="text-lg font-semibold">{money(l.total,l.moneda)}</p></div><div className="mt-3 grid gap-2 sm:grid-cols-3">{[['Sueldo neto',Number(l.sueldo)-Number(l.descuentos)],['Comisiones',l.comisiones],['Bonos',l.bonos]].map(([k,n])=><div key={String(k)} className="rounded-lg bg-brand-50 p-2"><p className="text-xs text-brand-600">{k}</p><p className="font-medium">{money(Number(n),l.moneda)}</p></div>)}</div>{crear&&l.estado==='APROBADA'&&!l.pendiente&&l.total>0&&<Button size="sm" className="mt-3" disabled={bloqueado||!habilitadas.some(c=>c.idMoneda===l.idMoneda)} onClick={()=>setDestino({tipo:'LIQUIDACION',id:l.id,asesor:l.asesor,idMoneda:l.idMoneda,moneda:l.moneda,monto:l.total})}>Registrar desembolso</Button>}{l.estado==='APROBADA'&&l.total===0&&<p className="mt-2 text-xs text-amber-800">Total cero: requiere cierre administrativo sin transferencia.</p>}</div>)}</div>}</Card>
 <Card className="p-5"><h2 className="flex items-center gap-2 font-semibold"><Receipt className="h-5 w-5"/>Historial de operaciones de asesores</h2><div className="mt-3 flex flex-wrap gap-2">{[['TODAS','Todas'],['PENDIENTE','Por confirmar'],['CONFIRMADO','Confirmadas'],['RECHAZADO','Rechazadas']].map(([k,v])=><Button key={k} size="sm" variant={filtro===k?'primary':'secondary'} onClick={()=>setFiltro(k)} disabled={bloqueado}>{v}</Button>)}</div>{!datos.operaciones.some(o=>filtro==='TODAS'||o.estado===filtro)?<p className="mt-3 rounded-lg border border-brand-100 p-6 text-center text-sm text-brand-500">Sin operaciones registradas.</p>:<div className="mt-3 space-y-2">{datos.operaciones.filter(o=>filtro==='TODAS'||o.estado===filtro).map(o=><div key={o.id} className="rounded-xl border border-brand-100 p-4"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">ASE-FIN-{o.id} · {o.asesor}</p><p className="text-xs text-brand-600">{o.tipo==='LIQUIDACION'?'LIQ':'REC'}-{o.origen} · {estados[o.estado]??o.estado} · {fecha(o.fecha)}</p><p className="text-xs text-brand-500">{o.cuenta} · Operación {o.referencia}</p></div><p className="text-lg font-semibold">{money(o.monto,o.moneda)}</p></div><p className="mt-2 text-xs text-brand-600">Registró: {o.registro??'—'}{o.decision?' · Resolvió: '+o.decision:''}</p>{o.sustento&&<p className="mt-1 break-words text-xs">{o.sustento}</p>}<div className="mt-2 flex flex-wrap gap-2"><Button icon={Download} size="sm" disabled={lectura||bloqueado} onClick={()=>void descargar(o)}>Descargar voucher</Button>{editar&&o.estado==='PENDIENTE'&&<Button size="sm" variant="primary" disabled={bloqueado} onClick={()=>setResolver(o)}>Revisar operación</Button>}</div></div>)}</div>}</Card></>}
 </div>;
}

/** Misma autorización de egresos, centralizada en Cuentas Bancarias. */
export function CuentasEgresosPanel({revision=0,onCambio}:{revision?:number;onCambio?:()=>void}){
 const {can,user}=useAuth();const gerencia=user.roles.includes('Gerencia')&&can('finance.edit')&&can('advisors.commercial_configure');
 const [datos,setDatos]=useState<Datos|null>(null),[cuenta,setCuenta]=useState<Cuenta|undefined>(),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[rev,setRev]=useState(0);
 useEffect(()=>{const a=new AbortController();setDatos(null);setError('');setCuenta(undefined);void coreApi.get<Datos>(ruta,{cache:'no-store',signal:a.signal}).then(r=>{if(!a.signal.aborted)setDatos(r);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar.');});return()=>a.abort();},[rev,revision]);
 return <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-2"><div><h2 className="flex items-center gap-2 font-semibold"><Landmark className="h-5 w-5"/>Cuentas habilitadas para egresos</h2><p className="mt-1 text-xs text-brand-600">Autorización de Gerencia mediante MFA.</p></div><Button icon={RefreshCw} disabled={!!cuenta} onClick={()=>setRev(n=>n+1)}>Actualizar</Button></div>{error&&<p role="alert" className="mt-3 text-sm text-rose-700">{error}</p>}{mensaje&&<p role="status" className="mt-3 text-sm text-emerald-700">{mensaje}</p>}{!datos&&!error&&<p className="mt-3 text-sm">Consultando cuentas…</p>}
 {datos&&<div className="mt-3 grid gap-2 sm:grid-cols-2 lg:grid-cols-3">{datos.cuentas.filter(c=>c.nombre!=='SGI-Monolithe - Banco DEMO').map(c=><div key={c.id} className="rounded-xl border border-brand-100 p-4"><p className="font-semibold">{c.nombre}</p><p className="text-xs text-brand-600">{c.moneda} · {c.egresos?'Egresos habilitados':'Egresos no habilitados'}</p>{gerencia&&<Button className="mt-2" size="sm" disabled={!!cuenta} onClick={()=>{setCuenta(c);setMensaje('');}}>{c.egresos?'Deshabilitar egresos':'Habilitar egresos'}</Button>}</div>)}</div>}
 {cuenta&&<Decision key={cuenta.id} cuenta={cuenta} onCancelar={()=>setCuenta(undefined)} onGuardado={()=>{setCuenta(undefined);setMensaje('Autorización actualizada.');setRev(n=>n+1);onCambio?.();}}/>}</Card>;
}
