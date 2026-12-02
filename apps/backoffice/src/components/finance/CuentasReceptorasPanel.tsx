import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { RefreshCwIcon, LandmarkIcon, ShieldCheckIcon, SmartphoneIcon, WalletIcon, Trash2Icon, LockKeyholeIcon } from 'lucide-react';
import { Card, CardHeader } from '../ui/Card';
import { Button, IconButton } from '../ui/Button';
import { Modal } from '../ui/Modal';
import { Alert, EmptyState } from '../ui/Feedback';
import { Input, Select } from '../ui/Field';
import { useAuth } from '../../contexts/AuthContext';
import { crmBackend, type CrmCuentasVenta } from '../../services/crmBackend';

type Moneda='PEN'|'USD';
type TipoCuenta='BANCO'|'CAJA'|'BILLETERA_DIGITAL';
const bancos=['BCP','Interbank','BBVA','Banco de la Nación','Otro banco'] as const;
const tiposCuenta=[
 {value:'BANCO',label:'Cuenta bancaria',descripcion:'Transferencias y depósitos',icon:LandmarkIcon},
 {value:'BILLETERA_DIGITAL',label:'Yape / Plin',descripcion:'Un celular compartido',icon:SmartphoneIcon},
 {value:'CAJA',label:'Caja',descripcion:'Recepción de efectivo',icon:WalletIcon},
] as const;
const inicio={tipo:'BANCO' as TipoCuenta,nombre:'',banco:'',titular:'',numeroCuenta:'',cci:'',moneda:'PEN' as Moneda};
const digitos=(v:string)=>v.replace(/[^0-9]/g,'');
export function CuentasReceptorasPanel(){
  const {can}=useAuth();
  const [datos,setDatos]=useState<CrmCuentasVenta|null>(null);
  const [form,setForm]=useState(inicio);
  const [otroBanco,setOtroBanco]=useState(false);
  const [revision,setRevision]=useState(0);
  const [cargando,setCargando]=useState(true);
  const [guardando,setGuardando]=useState(false);
  const [error,setError]=useState('');
  const [confirmacion,setConfirmacion]=useState(false);
  const [operacion,setOperacion]=useState<{accion:'ALTA';datos:typeof inicio}|{accion:'BAJA';cuenta:CrmCuentasVenta['cuentas'][number]}|null>(null);
  const [codigo,setCodigo]=useState('');
  const [errorMfa,setErrorMfa]=useState('');
  const cerrarMfa=()=>{if(!guardando){setOperacion(null);setCodigo('');setErrorMfa('');}};
  const cargar=()=>setRevision(n=>n+1);
  useEffect(()=>{
    let active=true;setCargando(true);setError('');
    void crmBackend.cuentasReceptorasVenta()
      .then(r=>{if(active)setDatos(r);})
      .catch(e=>{if(active){setDatos(null);setError(e instanceof Error?e.message:'No se pudieron consultar cuentas.');}})
      .finally(()=>{if(active)setCargando(false);});
    return ()=>{active=false;};
  },[revision]);

  useEffect(()=>{setConfirmacion(false);},[form]);
  const puedeCrear=can('finance.edit')&&can('financing.configure')&&Boolean(datos?.puedeConfigurar);
  const numeroValido=form.tipo==='CAJA'||(form.tipo==='BANCO'?/^\d{8,30}$/.test(form.numeroCuenta):/^9\d{8}$/.test(form.numeroCuenta))&&!/^([0-9])\1+$/.test(form.numeroCuenta);
  const valido=form.nombre.trim().length>=5&&form.banco.trim().length>=3&&form.titular.trim().length>=5
    &&numeroValido&&(form.tipo!=='BANCO'||!form.cci||(/^\d{20}$/.test(form.cci)&&!/^([0-9])\1+$/.test(form.cci)))&&confirmacion;
  const cambiarTipo=(tipo:TipoCuenta)=>{
    if(guardando||tipo===form.tipo)return;
    setForm(s=>({...inicio,tipo,titular:s.titular,banco:tipo==='BILLETERA_DIGITAL'?'Yape / Plin':'',moneda:'PEN'}));
    setOtroBanco(false);setConfirmacion(false);
  };
  const guardar=()=>{
    if(!puedeCrear||!valido||guardando)return;
    setCodigo('');setErrorMfa('');setOperacion({accion:'ALTA',datos:{...form}});
  };
  const confirmarMfa=async()=>{
    if(!puedeCrear||!operacion||guardando||!/^[0-9]{6}$/.test(codigo))return;
    setGuardando(true);setErrorMfa('');
    const codigoTemporal=codigo;setCodigo('');
    try{
      if(operacion.accion==='BAJA'){
        const r=await crmBackend.desactivarCuentaReceptora(operacion.cuenta.idCuenta,codigoTemporal);
        if(!r.desactivada||r.idCuenta!==operacion.cuenta.idCuenta)throw new Error('No se pudo confirmar la desactivación.');
        toast.success('Cuenta receptora desactivada',{description:r.nombre});
      }else{
        const d=operacion.datos;
        const r=await crmBackend.gestionarCuentaReceptora({accion:'ALTA',tipo:d.tipo,nombre:d.nombre.trim(),entidad:d.banco.trim(),titular:d.titular.trim(),numero:d.tipo==='CAJA'?null:d.numeroCuenta,cci:d.tipo==='BANCO'?d.cci||null:null,moneda:d.moneda,codigo:codigoTemporal});
        if(!r.idCuenta||!r.auditoriaRegistrada)throw new Error('No se pudo confirmar el registro.');
        toast.success('Cuenta receptora registrada',{description:r.nombre});
        setForm(inicio);setOtroBanco(false);setConfirmacion(false);
      }
      setOperacion(null);cargar();
    }catch(e){
      setErrorMfa(e instanceof Error?e.message:'No se pudo confirmar el cambio. Consulta las cuentas antes de reintentar.');
      cargar();
    }finally{setGuardando(false);}
  };

  return <div className="space-y-4">
    <Card>
      <CardHeader title="Cuentas disponibles para conciliación"
        description="Selecciona una cuenta autorizada según el método de pago."
        actions={<Button variant="secondary" icon={RefreshCwIcon} disabled={cargando}
          onClick={cargar}>Actualizar</Button>}/>
      {cargando&&<p className="p-5 text-sm text-brand-500">Consultando cuentas…</p>}
      {error&&<div className="p-4"><Alert tone="danger" title="Error de consulta">{error}</Alert></div>}
      {!cargando&&!error&&datos?.cuentas.length===0&&
        <EmptyState title="No hay cuentas receptoras configuradas"
          description="Registra una cuenta bancaria, una billetera o una caja para continuar."/>}
      {!cargando&&!error&&Boolean(datos?.cuentas.length)&&
        <div className="grid gap-3 p-4 md:grid-cols-2 xl:grid-cols-3">
          {datos?.cuentas.map(c=><div key={c.idCuenta}
            className="flex items-start gap-3 rounded-xl border border-brand-200 bg-white p-4">
            <span className="rounded-lg bg-brand-50 p-2 text-brand-700"><LandmarkIcon size={20}/></span>
            <div className="min-w-0">
              <p className="font-semibold text-brand-900">{c.nombre}</p>
              <p className="text-xs text-brand-500">{c.banco||c.tipo} · {c.moneda||c.idMoneda}</p>
              <p className="mt-2 font-mono text-xs text-brand-700">
                {c.terminaEn?`•••• ${c.terminaEn}`:c.codigo}
              </p>
            </div>
            {puedeCrear&&<IconButton icon={Trash2Icon} label={'Desactivar '+c.nombre} className="ml-auto text-rose-600 hover:bg-rose-50 hover:text-rose-700" disabled={guardando||!!operacion} onClick={()=>{setCodigo('');setErrorMfa('');setOperacion({accion:'BAJA',cuenta:c});}}/>}
          </div>)}
        </div>}
    </Card>
    {puedeCrear&&<Card>
      <CardHeader title="Registrar cuenta receptora"
        description="Selecciona el tipo de cuenta y completa sus datos. Configuración exclusiva de Gerencia."/>
      <div className="grid gap-4 p-5 sm:grid-cols-2">
        <fieldset className="min-w-0 sm:col-span-2">
          <legend className="mb-2 text-xs font-semibold text-brand-700">Tipo de cuenta *</legend>
          <div className="grid gap-2 sm:grid-cols-3">
            {tiposCuenta.map(t=><label key={t.value} className={'flex cursor-pointer items-center gap-3 rounded-lg border p-3 transition-colors focus-within:ring-2 focus-within:ring-brand-500 '+(form.tipo===t.value?'border-brand-700 bg-brand-50':'border-brand-200 bg-white hover:bg-brand-50/50')}>
              <input type="radio" name="tipo-cuenta-receptora" value={t.value} checked={form.tipo===t.value} disabled={guardando} onChange={()=>cambiarTipo(t.value)} className="shrink-0"/>
              <t.icon className="h-5 w-5 shrink-0 text-brand-700" aria-hidden="true"/>
              <span className="min-w-0"><span className="block text-sm font-semibold text-brand-900">{t.label}</span><span className="block text-xs text-brand-500">{t.descripcion}</span></span>
            </label>)}
          </div>
        </fieldset>
        <label className="text-xs font-semibold text-brand-700">
          {form.tipo==='CAJA'?'Nombre de la caja':'Nombre para identificar la cuenta'} *
          <Input className="mt-1" maxLength={120} value={form.nombre}
            placeholder={form.tipo==='BANCO'?'Cuenta principal de cobranzas':form.tipo==='CAJA'?'Caja principal':'Yape / Plin — Cobranzas'}
            onChange={e=>setForm(s=>({...s,nombre:e.target.value}))}/>
        </label>
        <label className="text-xs font-semibold text-brand-700">
          {form.tipo==='BANCO'?'Entidad bancaria':form.tipo==='CAJA'?'Sede / ubicación de caja':'Proveedor de billetera'} *
          {form.tipo==='BANCO'?<>
            <Select className="mt-1" value={otroBanco?'Otro banco':form.banco} onChange={e=>{setOtroBanco(e.target.value==='Otro banco');setForm(s=>({...s,banco:e.target.value==='Otro banco'?'':e.target.value}));setConfirmacion(false);}}>
              <option value="">Seleccione el banco</option>{bancos.map(b=><option key={b} value={b}>{b}</option>)}
            </Select>
            {otroBanco&&<Input className="mt-2" maxLength={120} value={form.banco} placeholder="Nombre del banco" onChange={e=>setForm(s=>({...s,banco:e.target.value}))}/>}
          </>:form.tipo==='BILLETERA_DIGITAL'?<Input className="mt-1" value="Yape / Plin" readOnly/>:<Input className="mt-1" maxLength={120} value={form.banco} placeholder="Sede autorizada" onChange={e=>setForm(s=>({...s,banco:e.target.value}))}/>}
        </label>
        <label className="text-xs font-semibold text-brand-700 sm:col-span-2">
          {form.tipo==='CAJA'?'Responsable autorizado':form.tipo==='BILLETERA_DIGITAL'?'Titular de la billetera':'Titular legal de la cuenta'} *
          <Input className="mt-1" maxLength={180} value={form.titular}
            placeholder="Titular o responsable según autorización"
            onChange={e=>setForm(s=>({...s,titular:e.target.value}))}/>
        </label>
        {form.tipo!=='CAJA'&&<label className="text-xs font-semibold text-brand-700">
          {form.tipo==='BANCO'?'Número de cuenta':'Celular asociado a Yape y Plin'} (solo dígitos) *
          <Input className="mt-1" inputMode="numeric" maxLength={form.tipo==='BANCO'?30:9}
            autoComplete="off" value={form.numeroCuenta}
            onChange={e=>setForm(s=>({...s,numeroCuenta:digitos(e.target.value)}))}/>
          <span className="mt-1 block font-normal text-brand-500">{form.tipo==='BANCO'?'Entre 8 y 30 dígitos.':'9 dígitos, comienza con 9. Un mismo número para ambos servicios.'}</span>
        </label>}
        {form.tipo==='BANCO'&&<label className="text-xs font-semibold text-brand-700">
          CCI (opcional)
          <Input className="mt-1" inputMode="numeric" maxLength={20}
            autoComplete="off" value={form.cci}
            onChange={e=>setForm(s=>({...s,cci:digitos(e.target.value)}))}/>
          <span className="mt-1 block font-normal text-brand-500">Si se indica, debe tener 20 dígitos.</span>
        </label>}
        <label className="text-xs font-semibold text-brand-700">
          Moneda *
          {form.tipo==='BILLETERA_DIGITAL'?<Input className="mt-1" value="PEN — Soles" readOnly/>:<Select className="mt-1" value={form.moneda} onChange={e=>setForm(s=>({...s,moneda:e.target.value as Moneda}))}>
            <option value="PEN">PEN — Soles</option><option value="USD">USD — Dólares</option>
          </Select>}
        </label>
        <div className="flex items-center gap-2 self-end rounded-lg bg-brand-50 p-3 text-xs text-brand-700">
          <ShieldCheckIcon size={18}/>
          Acceso exclusivo de Gerencia · verificación MFA
        </div>
        <label className="flex items-start gap-2 sm:col-span-2">
          <input type="checkbox" checked={confirmacion}
            onChange={e=>setConfirmacion(e.target.checked)}/>
          <span className="text-xs text-brand-700">
            Confirmo que los datos son correctos y que la cuenta está autorizada por la empresa para recibir ingresos.
          </span>
        </label>
        <div className="sm:col-span-2 flex justify-end">
          <Button variant="primary" disabled={!valido||guardando||!!operacion}
            onClick={guardar}>
            {guardando?'Registrando…':'Registrar cuenta receptora'}
          </Button>
        </div>
      </div>
    </Card>}
    <Modal open={!!operacion} onClose={cerrarMfa} title={operacion?.accion==='BAJA'?'Desactivar cuenta receptora':'Confirmar registro de cuenta'}
      description="Verificación con el autenticador financiero de MONOLITHE."
      footer={<><Button disabled={guardando} onClick={cerrarMfa}>Cancelar</Button><Button variant={operacion?.accion==='BAJA'?'danger':'primary'} icon={LockKeyholeIcon} disabled={guardando||codigo.length!==6||!puedeCrear} onClick={()=>void confirmarMfa()}>{guardando?'Verificando…':operacion?.accion==='BAJA'?'Desactivar cuenta':'Confirmar registro'}</Button></>}>
      <div className="space-y-3">
        <p className="text-sm font-semibold text-brand-900">{operacion?.accion==='BAJA'?operacion.cuenta.nombre:operacion?.datos.nombre}</p>
        {operacion?.accion==='BAJA'&&<Alert tone="warning" title="Retirar de futuros cobros">La cuenta dejará de estar disponible. Los pagos y movimientos anteriores se conservan.</Alert>}
        <label className="block text-xs font-medium text-brand-700">Código de autenticación (6 dígitos)
          <Input className="mt-1" type="password" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={codigo} disabled={guardando} onChange={e=>setCodigo(digitos(e.target.value).slice(0,6))}/>
        </label>
        <p className="text-xs text-brand-500">Usa el mismo autenticador configurado para los planes de financiamiento. Cada operación requiere un código nuevo.</p>
        {errorMfa&&<Alert tone="danger" title="No se confirmó la operación">{errorMfa}</Alert>}
      </div>
    </Modal>
    {!puedeCrear&&!cargando&&!error&&
      <p className="text-xs text-brand-500">La configuración de cuentas corresponde exclusivamente a Gerencia autorizada.</p>}
  </div>;
}
