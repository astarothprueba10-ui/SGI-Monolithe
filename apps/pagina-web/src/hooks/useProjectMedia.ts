import {useEffect,useState} from 'react';
import {obtenerImagenesProyecto,obtenerEstadoGaleria,urlImagenProyecto,type ImagenProyectoPublica} from '../services/api';
type State={id:number;items:ImagenProyectoPublica[];managed:('GALERIA'|'AREA')[]|null;loading:boolean;error:boolean};
export function useProjectMedia(id:number){
 const [state,setState]=useState<State>({id,items:[],managed:null,loading:true,error:false});
 useEffect(()=>{const c=new AbortController();setState({id,items:[],managed:null,loading:true,error:false});if(id>0)Promise.all([obtenerImagenesProyecto(id,c.signal),obtenerEstadoGaleria(id,c.signal)]).then(([items,managed])=>{if(!c.signal.aborted)setState({id,items,managed,loading:false,error:false})}).catch(()=>{if(!c.signal.aborted)setState({id,items:[],managed:null,loading:false,error:true})});return()=>c.abort()},[id]);
 const current=state.id===id?state:{id,items:[],managed:null,loading:true,error:false};
 return current;
}
export function imageCaption(m:ImagenProyectoPublica){return m.titulo+' · '+(m.tipo==='FOTO'?'Fotografía':'Render referencial')+(m.detalle?' · '+m.detalle:'')}
export function projectGallery(items:ImagenProyectoPublica[],id:number,category?:'GALERIA'|'AREA'){
 return items.filter(x=>!category||x.categoria===category).map(m=>({src:urlImagenProyecto(id,m.id),caption:imageCaption(m)}));
}
