import {createContext,useContext,useEffect,useRef,useState,type ReactNode} from 'react';
import {Modal} from './ui/Modal';
import {Button} from './ui/Button';
type Confirm=(message:string)=>Promise<boolean>;
const Context=createContext<Confirm>(async()=>false);
export function CmsConfirmProvider({children}:{children:ReactNode}){
 const [message,setMessage]=useState<string|null>(null);
 const resolver=useRef<((value:boolean)=>void)|null>(null);
 function finish(value:boolean){const done=resolver.current;resolver.current=null;setMessage(null);done?.(value)}
 function confirm(text:string){if(resolver.current)return Promise.resolve(false);return new Promise<boolean>(resolve=>{resolver.current=resolve;setMessage(text)})}
 useEffect(()=>()=>{resolver.current?.(false);resolver.current=null},[]);
 const destructive=!!message&&/descartar|retirar|quitar|eliminar/i.test(message);
 return <Context.Provider value={confirm}>{children}<Modal open={message!==null} onClose={()=>finish(false)} title="Confirmar operación" footer={<><Button onClick={()=>finish(false)}>Cancelar</Button><Button variant={destructive?'danger':'primary'} onClick={()=>finish(true)}>Confirmar</Button></>}><p className="text-sm leading-relaxed text-brand-800">{message}</p></Modal></Context.Provider>
}
export const useCmsConfirm=()=>useContext(Context);
