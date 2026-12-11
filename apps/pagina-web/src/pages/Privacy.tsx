import { Link } from 'react-router-dom';
import {useContactInfo} from '../contexts/EditorialContext';

export function Privacy(){
 const contactInfo=useContactInfo();
 return <main className="shell max-w-3xl py-16 sm:py-24">
  <p className="text-xs font-semibold uppercase tracking-widest text-brand">Información sobre tus datos</p>
  <h1 className="mt-3 font-display text-4xl text-night">Privacidad</h1>
  <div className="mt-8 space-y-5 text-sm leading-relaxed text-muted">
   <p>MONOLITHE recoge el nombre y el número de celular que proporcionas para gestionar tu solicitud de información inmobiliaria y contactarte sobre ella. No es necesario proporcionar tu documento de identidad ni tu correo electrónico en el formulario rápido.</p>
   <p>La solicitud puede quedar vinculada al proyecto que estás consultando y a la procedencia de la visita (por ejemplo, una campaña o anuncio). El equipo comercial autorizado gestiona la consulta en el CRM.</p>
   <p>Enviar una solicitud no formaliza una compra, reserva ni autorización para campañas publicitarias ajenas a tu consulta.</p>
   <p>Puedes solicitar acceso, rectificación, cancelación u oposición al tratamiento de tus datos, o revocar tu autorización, comunicándote con MONOLITHE a través de <a className="font-medium underline" href={`mailto:${contactInfo.email}`}>{contactInfo.email}</a>.</p>
   <p>Consulta también nuestros canales de <Link className="underline" to="/contacto">contacto</Link>.</p>
  </div>
 </main>;
}
