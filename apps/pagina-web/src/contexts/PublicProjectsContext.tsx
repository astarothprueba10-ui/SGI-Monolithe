import {createContext,useCallback,useContext,useEffect,useState,type ReactNode} from 'react';
import {obtenerProyectosPublicos,type ProyectoDto} from '../services/api';

interface PublicProjectsState {
 proyectos:ProyectoDto[];
 cargando:boolean;
 error:boolean;
 reintentar:()=>void;
}
const Context=createContext<PublicProjectsState|null>(null);
export function PublicProjectsProvider({children}:{children:ReactNode}){
 const [proyectos,setProyectos]=useState<ProyectoDto[]>([]);
 const [cargando,setCargando]=useState(true);
 const [error,setError]=useState(false);
 const [revision,setRevision]=useState(0);
 const reintentar=useCallback(()=>setRevision(v=>v+1),[]);
 useEffect(()=>{
   let active=true;let timer:number|undefined;let timeout:number|undefined;let controller:AbortController|undefined;
   setCargando(true);setError(false);setProyectos([]);
   const delays=[1000,2000,4000,8000,12000,15000,20000];
   async function load(attempt:number){
      if(!active)return;
      controller=new AbortController();
      timeout=window.setTimeout(()=>controller?.abort(),12000);
      try{
        const data=await obtenerProyectosPublicos(controller.signal);
        if(active){setProyectos(data);setError(false);setCargando(false);}
      }catch(e){
        if(!active)return;
        if(attempt<delays.length){timer=window.setTimeout(()=>void load(attempt+1),delays[attempt]);}
        else{console.warn('No fue posible consultar el catálogo público',e instanceof Error?e.message:'Error de conexión');setError(true);setCargando(false);}
      }finally{window.clearTimeout(timeout);}
   }
   void load(0);
   return()=>{active=false;controller?.abort();window.clearTimeout(timer);window.clearTimeout(timeout);};
 },[revision]);
 return <Context.Provider value={{proyectos,cargando,error,reintentar}}>{children}</Context.Provider>;
}
export function usePublicProjects(){
 const context=useContext(Context);
 if(!context)throw new Error('usePublicProjects requiere PublicProjectsProvider');
 return context;
}
