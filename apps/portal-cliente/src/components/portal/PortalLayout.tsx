import { useEffect, useState } from 'react';
import { Outlet, useLocation } from 'react-router-dom';
import { XIcon } from 'lucide-react';
import { PortalHeader } from './PortalHeader';
import { PortalSidebar } from './PortalSidebar';
import { Logo } from '../Logo';
import { MobileDrawer } from '../ui/MobileDrawer';

export function PortalLayout() {
  const [menuOpen, setMenuOpen] = useState(false);
  const [collapsed,setCollapsed]=useState(()=>{
    try{return localStorage.getItem('portal.sidebar.collapsed')==='1'}catch{return false}
  });
  useEffect(()=>{
    try{localStorage.setItem('portal.sidebar.collapsed',collapsed?'1':'0')}catch{/* El menú sigue funcionando sin almacenamiento. */}
  },[collapsed]);
  const { pathname } = useLocation();

  useEffect(() => {
    setMenuOpen(false);
    window.scrollTo({ top: 0 });
  }, [pathname]);

  return (
    <div className="flex min-h-screen w-full bg-slateux-50">
      <aside id="portal-desktop-sidebar" className={`sticky top-0 hidden h-screen shrink-0 transition-[width] duration-200 motion-reduce:transition-none lg:block ${collapsed?'w-[76px]':'w-[264px]'}`}>
        <PortalSidebar collapsed={collapsed} onToggleCollapsed={()=>setCollapsed(v=>!v)} />
      </aside>

      <MobileDrawer open={menuOpen} onClose={() => setMenuOpen(false)} id="portal-mobile-navigation" label="Navegación del portal">
        <div className="relative flex h-full min-h-0 flex-col bg-ink-900">
          <button type="button" onClick={() => setMenuOpen(false)} aria-label="Cerrar navegación"
            className="absolute right-2 top-2 z-10 flex h-11 w-11 items-center justify-center rounded-md text-white/70 hover:bg-white/10 focus-visible:ring-2 focus-visible:ring-brass-400">
            <XIcon className="h-5 w-5" aria-hidden="true" />
          </button>
          <PortalSidebar onNavigate={() => setMenuOpen(false)} />
        </div>
      </MobileDrawer>

      <div className="flex min-w-0 flex-1 flex-col">
        <div className="flex h-12 items-center border-b border-slateux-200 bg-ink-900 px-4 lg:hidden">
          <Logo tone="light" size="sm" />
        </div>
        <PortalHeader onOpenMenu={() => setMenuOpen(true)} menuOpen={menuOpen} />
        <main className="mx-auto min-w-0 w-full max-w-[1680px] flex-1 px-4 py-6 sm:px-6 sm:py-8">
          <Outlet />
        </main>
        <footer className="border-t border-slateux-200 px-4 py-5 sm:px-6">
          <div className="mx-auto flex max-w-[1680px] flex-wrap items-center justify-between gap-2 text-[12px] text-slateux-400">
            <span>© 2026 Inmobiliaria Monolithe S.A.C. · SIGI v1.0</span>
            <span>
              Información confidencial de tu operación. Acceso monitoreado.
            </span>
          </div>
        </footer>
      </div>
    </div>);

}