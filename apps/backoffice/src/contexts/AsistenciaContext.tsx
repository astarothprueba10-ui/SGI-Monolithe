import {createContext,useContext,useEffect,useState,type ReactNode} from 'react';
import {useLocation} from 'react-router-dom';
import {useAuth} from './AuthContext';
import {coreApi} from '../lib/apiClient';

export type AplicabilidadAsistencia='consultando'|'aplica'|'exento'|'sin-configurar'|'no-disponible';
export const rutaMarcaciones='/crm/asesores-fundamentos/marcaciones';
const Contexto=createContext<AplicabilidadAsistencia>('consultando');

/** La autorización del rol no implica que exista obligación de asistir. La condición vigente del servidor manda. */
export function AsistenciaProvider({children}:{children:ReactNode}){
 const {can,user}=useAuth();
 const permiso=can('hr.attendance_self');
 const {pathname}=useLocation();
 const [estado,setEstado]=useState<AplicabilidadAsistencia>('consultando');
 useEffect(()=>{
  if(!permiso){setEstado('exento');return;}
  let activo=true,solicitud:AbortController|undefined;
  const consultar=()=>{
   solicitud?.abort();
   const a=new AbortController();solicitud=a;
   void coreApi.get<{aplicaAsistencia?:boolean|null}>(rutaMarcaciones+'/mias',{cache:'no-store',signal:a.signal})
    .then(r=>{if(activo&&!a.signal.aborted)setEstado(r?.aplicaAsistencia===false?'exento':r?.aplicaAsistencia===true?'aplica':r?.aplicaAsistencia===null?'sin-configurar':'no-disponible');})
    .catch(()=>{if(activo&&!a.signal.aborted)setEstado('no-disponible');});
  };
  const alVolver=()=>{if(!document.hidden)consultar();};
  consultar();
  window.addEventListener('focus',alVolver);
  document.addEventListener('visibilitychange',alVolver);
  const timer=window.setInterval(alVolver,60000);
  return()=>{activo=false;solicitud?.abort();window.removeEventListener('focus',alVolver);document.removeEventListener('visibilitychange',alVolver);window.clearInterval(timer);};
 },[permiso,user.id,pathname]);
 return <Contexto.Provider value={permiso?estado:'exento'}>{children}</Contexto.Provider>;
}

export function useAplicabilidadAsistencia(){return useContext(Contexto);}
export function mostrarAccesoAsistencia(estado:AplicabilidadAsistencia){return estado==='aplica'||estado==='sin-configurar';}
