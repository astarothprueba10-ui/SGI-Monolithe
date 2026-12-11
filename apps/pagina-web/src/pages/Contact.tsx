import { ClockIcon, MailIcon, MapPinIcon, MessageCircleIcon, PhoneIcon } from 'lucide-react';
import { PageHero } from '../components/public/PageHero';
import { LeadForm } from '../components/public/LeadForm';
import { portalClienteUrl } from '../data/site';
import { useContactInfo,useEditorial,safeHttps,useWebAsset } from '../contexts/EditorialContext';
import { IMAGES } from '../data/projects';

export function Contact() {
 const contactInfo=useContactInfo(),c=useEditorial();const cover=useWebAsset('CONTACTO_PORTADA');
 return (<>
  <PageHero crumbs={[{label:'Inicio',to:'/'},{label:'Contacto'}]} eyebrow={c.CONTACTO_PORTADA?.subtitulo??"Contacto"}
    title={c.CONTACTO_PORTADA?.titulo??"Conversemos sobre tu próximo terreno"}
    description={c.CONTACTO_PORTADA?.contenido??"Un asesor podrá ayudarte a conocer nuestros proyectos inmobiliarios."}
    image={cover||safeHttps(c.WEB_FOTOS?.contenido)||IMAGES.heroHouse}/>
  <section className="bg-white py-12 lg:py-20">
   <div className="shell grid gap-10 lg:grid-cols-[1.1fr_1fr] lg:items-start">
    <div className="space-y-5"><LeadForm/>
     <div className="rounded-2xl border border-line p-5"><h2 className="font-semibold text-night">¿Ya eres cliente?</h2>
       <p className="mt-2 text-sm text-muted">Consulta tus operaciones o solicita soporte desde tu cuenta.</p>
       <a href={portalClienteUrl} className="mt-3 inline-block font-semibold text-brand underline">Ir a mi cuenta</a>
     </div>
    </div>
{/* Datos de contacto */}
          <aside className="space-y-6">
            <div className="rounded-2xl bg-night p-7 text-white">
              <h2 className="font-display text-2xl">Canales de atención</h2>
              <ul className="mt-6 space-y-5 text-sm">
                <li className="flex gap-3">
                  <MessageCircleIcon className="h-5 w-5 shrink-0 text-gold" strokeWidth={1.6} />
                  <div>
                    <p className="font-semibold">WhatsApp</p>
                    <a
                      href={contactInfo.whatsappUrl}
                      target="_blank"
                      rel="noreferrer"
                      className="text-white/70 hover:text-gold-400">
                      
                      {contactInfo.whatsapp}
                    </a>
                  </div>
                </li>
                <li className="flex gap-3">
                  <PhoneIcon className="h-5 w-5 shrink-0 text-gold" strokeWidth={1.6} />
                  <div>
                    <p className="font-semibold">Teléfono</p>
                    <a
                      href={`tel:${contactInfo.phone.replace(/\s/g, '')}`}
                      className="text-white/70 hover:text-gold-400">
                      
                      {contactInfo.phone}
                    </a>
                  </div>
                </li>
                <li className="flex gap-3">
                  <MailIcon className="h-5 w-5 shrink-0 text-gold" strokeWidth={1.6} />
                  <div>
                    <p className="font-semibold">Correo</p>
                    <a href={`mailto:${contactInfo.email}`} className="text-white/70 hover:text-gold-400">
                      {contactInfo.email}
                    </a>
                  </div>
                </li>
                <li className="flex gap-3">
                  <MapPinIcon className="h-5 w-5 shrink-0 text-gold" strokeWidth={1.6} />
                  <div>
                    <p className="font-semibold">Oficina</p>
                    <p className="text-white/70">{contactInfo.address}</p>{contactInfo.mapUrl&&<a href={contactInfo.mapUrl} target="_blank" rel="noreferrer" className="underline">Ver ubicación</a>}
                  </div>
                </li>
                <li className="flex gap-3">
                  <ClockIcon className="h-5 w-5 shrink-0 text-gold" strokeWidth={1.6} />
                  <div>
                    <p className="font-semibold">Horario</p>
                    <p className="text-white/70">{contactInfo.schedule}</p>
                  </div>
                </li>
              </ul>

            </div>

          </aside>
        </div>
      </section>
    </>);

}