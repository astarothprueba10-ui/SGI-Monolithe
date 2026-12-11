import React, { useEffect } from 'react';
import { Outlet, useLocation } from 'react-router-dom';
import { MessageCircleIcon } from 'lucide-react';
import { Navbar } from './Navbar';
import { Footer } from './Footer';
import { EditorialProvider,useContactInfo,useEditorial,safeHttps,useWebAsset } from '../../contexts/EditorialContext';
import { PublicProjectsProvider } from '../../contexts/PublicProjectsContext';

export function PublicLayout() {
  return <PublicProjectsProvider><EditorialProvider><PublicLayoutContent /></EditorialProvider></PublicProjectsProvider>;
}

function PublicLayoutContent() {
  const { pathname } = useLocation();
  const contactInfo=useContactInfo(),c=useEditorial();const faviconAsset=useWebAsset('FAVICON'),seoAsset=useWebAsset('SEO_IMAGEN');
  useEffect(()=>{const seo=c.WEB_SEO;if(!seo)return;if(!pathname.startsWith('/proyectos/')) document.title=seo.titulo||'MONOLITHE';const setMeta=(key:string,value:string,property=false)=>{const attr=property?'property':'name';let meta=document.head.querySelector<HTMLMetaElement>('meta['+attr+'="'+key+'"]');if(!value){meta?.remove();return;}if(!meta){meta=document.createElement('meta');meta.setAttribute(attr,key);document.head.appendChild(meta);}meta.content=value;};if(!pathname.startsWith('/proyectos/'))setMeta('description',seo.subtitulo);setMeta('og:image',seoAsset?new URL(seoAsset,window.location.origin).href:safeHttps(seo.contenido),true);const favicon=faviconAsset||safeHttps(c.WEB_IMAGENES?.subtitulo);if(favicon){let link=document.querySelector<HTMLLinkElement>('link[rel="icon"]');if(!link){link=document.createElement('link');link.rel='icon';document.head.appendChild(link);}link.removeAttribute('type');link.href=favicon;}else document.querySelector('link[rel="icon"]')?.remove();},[c,pathname,faviconAsset,seoAsset]);

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'auto' });
  }, [pathname]);

  return (
    <div className="flex min-h-screen w-full flex-col bg-white">
      <Navbar />
      <main className="flex-1">
        <Outlet />
      </main>
      <Footer />

      <a
        href={contactInfo.whatsappUrl}
        target="_blank"
        rel="noopener noreferrer"
        aria-label="Chatear con MONOLITHE por WhatsApp"
        className="fixed bottom-5 right-5 z-40 inline-flex items-center gap-2 rounded-full bg-brand px-4 py-3 text-sm font-semibold text-white shadow-lift transition-[background-color,transform] duration-150 ease-out hover:bg-brand-700 active:translate-y-px">
        
        <MessageCircleIcon className="h-5 w-5" />
        <span className="hidden sm:inline">WhatsApp</span>
      </a>
    </div>);

}