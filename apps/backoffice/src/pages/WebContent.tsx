import {useState} from 'react';
import {CmsConfirmProvider} from '../components/CmsConfirmProvider';
import {ArrowLeft,Globe2,Building2,Images,LayoutDashboard} from 'lucide-react';
import {WebContentOverview,type WebWorkspace} from '../components/WebContentOverview';
import {HomeInstitutionalEditor} from '../components/HomeInstitutionalEditor';
import {EditorialHistory} from '../components/EditorialHistory';
import {ProjectPresentationEditor} from '../components/ProjectPresentationEditor';
import {WebAssetsEditor} from '../components/WebAssetsEditor';
import {HomeHeroEditor} from '../components/HomeHeroEditor';
import {useAuth} from '../contexts/AuthContext';
import {PageHeader} from '../components/ui/PageHeader';
import {ProjectMediaEditor} from '../components/ProjectMediaEditor';
import {WebContentVisibilidad} from '../components/WebContentVisibilidad';
const PUBLICACION_TEXTOS_HABILITADA=import.meta.env.VITE_CMS_PUBLICACION_TEXTOS_HABILITADA===undefined||import.meta.env.VITE_CMS_PUBLICACION_TEXTOS_HABILITADA==='true';
export function WebContent(){return <CmsConfirmProvider><WebContentWorkspace/></CmsConfirmProvider>}
function WebContentWorkspace(){
 const {can}=useAuth();
 const puedeEditar=can('web_content.edit'),puedePublicar=can('web_content.publish');
 const [panelActivo,setPanelActivo]=useState<WebWorkspace|'resumen'>('resumen');
 const [proyectosVisitados,setProyectosVisitados]=useState(false);
 const [galeriaVisitada,setGaleriaVisitada]=useState(false),[visibilidadRefresh,setVisibilidadRefresh]=useState(0);
 const [errorNavegacion,setErrorNavegacion]=useState(''),[somosBloqueado,setSomosBloqueado]=useState(false),[extraBloqueado,setExtraBloqueado]=useState(false);
 function cambiarPanel(destino:WebWorkspace|'resumen'){
  if(destino===panelActivo||(destino==='proyectos'&&!can('web_content.projects_visibility')))return;
  if(somosBloqueado||extraBloqueado){setErrorNavegacion('Guarda o deshaz los cambios pendientes antes de cambiar de sección.');return;}
  setErrorNavegacion('');
  if(panelActivo==='historial')setVisibilidadRefresh(n=>n+1);
  if(destino==='galeria')setGaleriaVisitada(true);
  if(destino==='proyectos')setProyectosVisitados(true);
  setPanelActivo(destino);
 }
  return (
    <div>
      <PageHeader title="Administrador web" description="Edita y publica el contenido comercial de MONOLITHE desde el Backoffice." />
      {panelActivo !== 'resumen' && <nav aria-label="Secciones del administrador web" className="mb-5 flex flex-wrap items-center gap-2">
        {([{ id: 'resumen', label: 'Resumen', icon: LayoutDashboard }, { id: 'inicio', label: 'Portada', icon: Globe2 }, { id: 'somos', label: 'Somos MONOLITHE', icon: Globe2 }, { id: 'valores', label: 'Propuestas', icon: Globe2 }, { id: 'nosotros', label: 'Nosotros', icon: Globe2 }, { id: 'contacto', label: 'Contacto', icon: Globe2 }, { id: 'configuracion', label: 'Configuración', icon: Globe2 }, { id: 'historial', label: 'Historial', icon: LayoutDashboard }, ...(can('web_content.projects_visibility') ? [{ id: 'proyectos' as const, label: 'Proyectos', icon: Building2 }] : []), { id: 'galeria', label: 'Multimedia', icon: Images }] as const).map(({ id, label, icon: Icon }) => <button key={id} type="button" aria-current={panelActivo === id ? 'page' : undefined}  onClick={() => cambiarPanel(id)} className={'flex items-center gap-2 rounded-lg border px-3 py-2 text-sm font-medium disabled:opacity-50 ' + (panelActivo === id ? 'border-brand-900 bg-brand-900 text-white' : 'border-brand-200 bg-white text-brand-700 hover:bg-brand-50')}><Icon size={17}/>{label}</button>)}
      </nav>}
      {errorNavegacion && <p role="alert" className="mb-4 rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900">{errorNavegacion}</p>}
      {panelActivo === 'resumen' && <WebContentOverview canManageProjects={can('web_content.projects_visibility')} onOpen={cambiarPanel}/>}
      {panelActivo !== 'resumen' && <button type="button"  className="mb-3 flex items-center gap-2 text-sm font-medium text-brand-600 hover:text-brand-900 disabled:opacity-50" onClick={() => cambiarPanel('resumen')}><ArrowLeft size={16}/> Volver al resumen</button>}
      {galeriaVisitada && <div id="editor-galeria" className={panelActivo === 'galeria' ? '' : 'hidden'}><ProjectMediaEditor canPublish={puedeEditar && puedePublicar}/></div>}
      {(panelActivo === 'somos' || panelActivo === 'valores' || panelActivo === 'nosotros' || panelActivo === 'contacto' || panelActivo === 'configuracion') && <HomeInstitutionalEditor key={panelActivo} group={panelActivo} canEdit={puedeEditar} canPublish={puedePublicar && PUBLICACION_TEXTOS_HABILITADA} onBlockedChange={setSomosBloqueado}/>}
      {panelActivo === 'historial' && <EditorialHistory canEdit={puedeEditar} canVisibility={can('web_content.projects_visibility')}/>}
      {panelActivo === 'configuracion' && <WebAssetsEditor canEdit={puedeEditar} canPublish={puedeEditar&&puedePublicar} onBlockedChange={setExtraBloqueado}/>}

      {panelActivo==='inicio'&&<HomeHeroEditor canEdit={puedeEditar} canPublish={puedePublicar} onBlockedChange={setSomosBloqueado}/>}
      <div id="editor-proyectos" className={panelActivo==='proyectos'?'':'hidden'}>
        {proyectosVisitados&&<WebContentVisibilidad key={visibilidadRefresh}/>}
        {panelActivo==='proyectos'&&<ProjectPresentationEditor canEdit={puedeEditar} canPublish={puedePublicar&&puedeEditar} onBlockedChange={setExtraBloqueado}/>}
      </div>
    </div>
  );
}
