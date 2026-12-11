import { useId, useRef, useState, type FormEvent } from 'react';
import { CheckCircle2Icon, MessageCircleIcon, UserRoundIcon, ArrowRightIcon, LockKeyholeIcon } from 'lucide-react';
import { Link } from 'react-router-dom';
import { registrarLeadWeb } from '../../services/api';
import {useContactInfo} from '../../contexts/EditorialContext';
import { esCelularPublicoValido, esNombrePublicoValido, filtrarNombrePublico } from '../../lib/publicContactPolicy';

export function LeadForm({ compact = false, idProyecto, idLote, codigoLote, onLoteNoDisponible }: { compact?: boolean; idProyecto?: number; idLote?:number; codigoLote?:string; onLoteNoDisponible?:()=>void }) {
  const id = useId();
  const {whatsappUrl}=useContactInfo();
  const [name,setName] = useState('');
  const [phone,setPhone] = useState('');
  const [busy,setBusy] = useState(false);
  const [success,setSuccess] = useState(false);
  const [errors,setErrors] = useState<{name?:string;phone?:string;send?:string}>({});
  const requestId = useRef<string | null>(null);
  const inFlight = useRef(false);
  const updatePhone = (value:string) => {
    let digits = value.replace(/[^0-9]/g,'');
    if (digits.length === 11 && digits.startsWith('51')) digits=digits.slice(2);
    setPhone(digits.slice(0,9)); requestId.current=null;
    setErrors(e=>({...e,phone:undefined,send:undefined}));
  };
  async function submit(e:FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (inFlight.current) return;
    const nombre=name.trim().replace(/ +/g,' ');
    const next:typeof errors={};
    if(nombre.length<2 || nombre.length>120 || !esNombrePublicoValido(nombre)) next.name='Ingresa un nombre válido.';
    if(!esCelularPublicoValido(phone)) next.phone='Ingresa un celular peruano de 9 dígitos que comience por 9.';
    setErrors(next);
    if(Object.keys(next).length) return;
    inFlight.current=true;setBusy(true);
    try {
      requestId.current ??= crypto.randomUUID();
      const u=new URLSearchParams(window.location.search);
      const utm=(key:string,max:number)=>u.get(key)?.trim().slice(0,max)||undefined;
      await registrarLeadWeb({idSolicitud:requestId.current,nombre,telefono:phone,idProyecto,idLote,
        autorizaContacto:true,utmOrigen:utm('utm_source',100),utmMedio:utm('utm_medium',100),utmCampana:utm('utm_campaign',150),
        utmContenido:utm('utm_content',150),utmTermino:utm('utm_term',150)});
      setSuccess(true);
    } catch (error) {
      if(error instanceof Error&&error.message==='LOTE_NO_DISPONIBLE'){setErrors({send:'Este lote ya no está disponible. Elige otro lote.'});onLoteNoDisponible?.();}
      else if(error instanceof Error&&error.message==='LEAD_DATOS_INVALIDOS')setErrors({send:'Revisa tu nombre y número de celular antes de volver a enviar.'});
      else if(error instanceof Error&&error.message==='LEAD_LIMITE')setErrors({send:'Hay demasiadas solicitudes. Espera un momento o comunícate por WhatsApp.'});
      else setErrors({send:'No pudimos confirmar tu solicitud. Reintenta con los mismos datos o comunícate directamente por WhatsApp.'});
    } finally { inFlight.current=false;setBusy(false); }
  }
  const panel=compact?'space-y-4':'space-y-4 rounded-[28px] border border-slate-200 bg-white p-5 shadow-xl sm:p-7';
  if(success) return <div className={panel+' text-center'} role="status">
    <CheckCircle2Icon className="mx-auto h-12 w-12 text-emerald-600"/>
    <h2 className="text-2xl font-bold text-night">¡Gracias por tu interés!</h2>
    <p className="text-sm leading-relaxed text-slate-600">Registramos tu solicitud. Un asesor de MONOLITHE podrá contactarte por WhatsApp para brindarte información.</p>
    <button type="button" className="text-sm font-semibold text-emerald-700 underline" onClick={()=>{setName('');setPhone('');requestId.current=null;setErrors({});setSuccess(false);}}>Enviar otra solicitud</button>
  </div>;
  const inputStyle='min-w-0 flex-1 bg-transparent px-3 py-4 text-base text-night outline-none placeholder:text-slate-400 disabled:opacity-60';
  return <form onSubmit={submit} noValidate className={panel}>
    <div className="space-y-2 text-center">
      <div className="mx-auto flex h-11 w-11 items-center justify-center rounded-2xl bg-emerald-50 text-emerald-700"><MessageCircleIcon size={23}/></div>
      <h2 className="text-2xl font-bold leading-tight tracking-tight text-night sm:text-[27px]">{codigoLote?'Cotiza el lote '+codigoLote:'Recibe información y cotiza por WhatsApp'}</h2>
      <p className="text-sm text-slate-500">{codigoLote?'Déjanos tu nombre y WhatsApp para recibir información de este lote.':'Déjanos tus datos y un asesor te ayudará a encontrar tu próximo terreno.'}</p>
    </div>
    <div>
      <label htmlFor={id+'-name'} className="sr-only">Tu nombre</label>
      <div className="flex items-center rounded-2xl border border-slate-200 bg-slate-50 px-3 focus-within:border-emerald-500 focus-within:ring-2 focus-within:ring-emerald-100">
        <UserRoundIcon className="shrink-0 text-slate-400" size={20}/>
        <input id={id+'-name'} className={inputStyle} autoComplete="name" placeholder="Tu nombre" value={name} maxLength={120} disabled={busy} required aria-invalid={!!errors.name} onChange={e=>{setName(filtrarNombrePublico(e.target.value).slice(0,120));requestId.current=null;setErrors(x=>({...x,name:undefined,send:undefined}));}}/>
      </div>
      {errors.name&&<p role="alert" className="mt-1 text-xs text-red-700">{errors.name}</p>}
    </div>
    <div>
      <label htmlFor={id+'-phone'} className="sr-only">Tu WhatsApp</label>
      <div className="flex items-center rounded-2xl border border-slate-200 bg-slate-50 px-3 focus-within:border-emerald-500 focus-within:ring-2 focus-within:ring-emerald-100">
        <span className="flex shrink-0 items-center gap-2 border-r border-slate-300 pr-3 text-sm font-semibold text-night"><svg viewBox="0 0 30 20" width="24" height="16" role="img" aria-label="Perú" className="rounded-[2px] ring-1 ring-black/10"><rect width="30" height="20" fill="#D91023"/><rect x="10" width="10" height="20" fill="#fff"/></svg><span>+51</span></span>
        <input id={id+'-phone'} className={inputStyle} type="tel" inputMode="numeric" autoComplete="tel-national" placeholder="Tu WhatsApp (9 dígitos)" value={phone} disabled={busy} required aria-invalid={!!errors.phone} onChange={e=>updatePhone(e.target.value)}/>
      </div>
      {errors.phone&&<p role="alert" className="mt-1 text-xs text-red-700">{errors.phone}</p>}
    </div>
    {errors.send&&<div role="alert" className="space-y-2 rounded-xl bg-red-50 p-3 text-sm text-red-700"><p>{errors.send}</p><a href={whatsappUrl} target="_blank" rel="noopener noreferrer" className="inline-flex items-center gap-2 font-semibold underline"><MessageCircleIcon size={16}/> Chatear por WhatsApp</a></div>}
    <button type="submit" disabled={busy} className="flex min-h-14 w-full items-center justify-center gap-2 rounded-2xl bg-emerald-600 px-3 py-4 text-base font-bold text-white shadow-lg shadow-emerald-600/20 transition hover:bg-emerald-700 disabled:opacity-60">
      <MessageCircleIcon size={21}/>{busy?'Registrando…':codigoLote?'Solicitar cotización':'Solicitar información'}<ArrowRightIcon size={19}/>
    </button>
    <p className="flex items-start justify-center gap-1.5 text-xs leading-relaxed text-slate-500"><LockKeyholeIcon size={14} className="mt-0.5 shrink-0"/><span>Al solicitar información, autorizas que MONOLITHE te contacte para atender tu consulta. <Link to="/privacidad" className="font-medium underline">Privacidad</Link>.</span></p>
  </form>;
}
