-- 333: aprobación y desembolso de remuneraciones generales. No ejecuta transferencias bancarias.
BEGIN;
ALTER TABLE sgi_asesores_privado.fin_operaciones ALTER COLUMN id_asesor DROP NOT NULL,
 ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador),
 ADD CONSTRAINT fin_operacion_beneficiario_rrhh CHECK ((id_asesor IS NOT NULL AND id_trabajador IS NULL) OR (id_asesor IS NULL AND id_trabajador IS NOT NULL AND tipo='LIQUIDACION'));
ALTER TABLE sgi_asesores_privado.liquidaciones DROP CONSTRAINT liquidacion_rrhh_sin_desembolso;
ALTER TABLE sgi_asesores_privado.liquidaciones ADD CONSTRAINT liquidacion_rrhh_estado CHECK (id_trabajador IS NULL OR estado IN ('REVISADA','APROBADA','OBSERVADA','ANULADA','PAGADA','LIQUIDADA_SIN_PAGO'));

CREATE FUNCTION sgi_asesores_privado.exigir_beneficiario_distinto(p_actor bigint,p_trabajador bigint) RETURNS void
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF p_trabajador IS NOT NULL AND EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.rrhh_trabajadores w USING(id_persona) WHERE w.id_trabajador=p_trabajador AND u.id_usuario=p_actor)
 THEN RAISE EXCEPTION 'ASESOR_DENEGADO|No puede registrar o confirmar su propia remuneración.'; END IF;
END $$;

CREATE FUNCTION public.sp_rrhh_liquidacion_decidir_v1(p_actor bigint,p_id bigint,p_accion text,p_huella text,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; d jsonb; nuevo text;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id AND id_trabajador IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación general inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,l.id_trabajador);
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='GERENCIA') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo Gerencia puede aprobar o anular.'; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=l.id_trabajador FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF p_accion IS NULL OR p_accion NOT IN ('APROBAR','ANULAR') OR l.huella IS DISTINCT FROM p_huella OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_accion='APROBAR' THEN
  IF l.estado<>'REVISADA' OR l.revisado_por=p_actor THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Revisión y aprobación requieren responsables distintos.'; END IF;
  d:=sgi_asesores_privado.preliquidar_trabajador(l.id_trabajador,l.periodo,l.id_liquidacion);
  IF NOT coalesce((d->>'listo')::boolean,false) OR d->>'huella' IS DISTINCT FROM l.huella OR (d->>'total')::numeric IS DISTINCT FROM l.total THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Conceptos cambiaron. Anule y vuelva a revisar.'; END IF;
  IF l.total=0 THEN
   IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo IN ('COMISION','BONO') AND x.importe<>0) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=p_id AND o.estado<>'RECHAZADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cierre sin pago incompatible con obligaciones.'; END IF;
   nuevo:='LIQUIDADA_SIN_PAGO';
  ELSE nuevo:='APROBADA'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado=nuevo,aprobado_por=p_actor,aprobado_en=now() WHERE id_liquidacion=p_id;
 ELSE
  IF l.estado NOT IN ('REVISADA','OBSERVADA','APROBADA') OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=p_id AND o.estado<>'RECHAZADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación no anulable; resolver registro financiero primero.'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado='ANULADA' WHERE id_liquidacion=p_id;
  UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id; nuevo:='ANULADA';
 END IF;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(p_id,nuevo,trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',p_id,'estado',nuevo);
END $$;
CREATE OR REPLACE FUNCTION public.sp_rrhh_liquidacion_anular_v1(p_actor bigint,p_id bigint,p_huella text,p_motivo text) RETURNS jsonb
 LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
 SELECT public.sp_rrhh_liquidacion_decidir_v1(p_actor,p_id,'ANULAR',p_huella,p_motivo)
 $$;

CREATE OR REPLACE FUNCTION sgi_asesores_privado.fin_validar_liq(p_id bigint)
 RETURNS sgi_asesores_privado.liquidaciones
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; datos jsonb;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación inexistente.'; END IF;
 IF l.id_trabajador IS NOT NULL THEN
  PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=l.id_trabajador FOR UPDATE;
 ELSE PERFORM 1 FROM public.com_asesores WHERE id_asesor=l.id_asesor FOR UPDATE; END IF;
 PERFORM 1 FROM public.ven_ventas v WHERE v.id_venta IN (
 SELECT (x.detalle->>'venta')::bigint FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo='COMISION'
 UNION SELECT (z->>'id')::bigint FROM sgi_asesores_privado.liquidacion_conceptos x CROSS JOIN LATERAL jsonb_array_elements(coalesce(x.detalle->'ventas','[]')) z WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo='BONO') ORDER BY v.id_venta FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF l.estado<>'APROBADA' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación no disponible para pagar.'; END IF;
 datos:=CASE WHEN l.id_trabajador IS NOT NULL THEN sgi_asesores_privado.preliquidar_trabajador(l.id_trabajador,l.periodo,l.id_liquidacion) ELSE sgi_asesores_privado.preliquidar(l.id_asesor,l.periodo,l.id_liquidacion) END;
 IF NOT coalesce((datos->>'listo')::boolean,false) OR datos->>'huella' IS DISTINCT FROM l.huella OR l.total IS DISTINCT FROM (datos->>'total')::numeric THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La liquidación cambió; requiere rectificación.'; END IF;
 RETURN l;
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_evidencia_v1(p_actor bigint, p_tipo text, p_origen bigint, p_nombre text, p_mime text, p_base64 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE d bytea; e sgi_asesores_privado.fin_evidencias%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.create');
 IF p_tipo IS NULL OR p_tipo NOT IN ('LIQUIDACION','RECUPERACION') OR p_origen IS NULL OR p_nombre IS NULL OR length(p_nombre) NOT BETWEEN 1 AND 180 OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png') OR p_base64 IS NULL OR length(p_base64)>1398104 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Evidencia inválida (máximo 1 MB).'; END IF;
 IF (p_tipo='LIQUIDACION' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_origen AND estado='APROBADA' AND total>0)) OR (p_tipo='RECUPERACION' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=p_origen AND estado='RECUPERACION_AUTORIZADA')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Origen no disponible.'; END IF;
 IF p_tipo='LIQUIDACION' THEN PERFORM sgi_asesores_privado.exigir_beneficiario_distinto(p_actor,(SELECT id_trabajador FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_origen)); END IF;
 BEGIN d:=decode(p_base64,'base64'); EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Archivo inválido.'; END;
 IF octet_length(d) NOT BETWEEN 8 AND 1048576 OR NOT (CASE p_mime WHEN 'application/pdf' THEN substring(d from 1 for 5)=decode('255044462d','hex') WHEN 'image/jpeg' THEN substring(d from 1 for 3)=decode('ffd8ff','hex') WHEN 'image/png' THEN substring(d from 1 for 8)=decode('89504e470d0a1a0a','hex') ELSE false END) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|El contenido no coincide con el formato.'; END IF;
 DELETE FROM sgi_asesores_privado.fin_evidencias x WHERE x.actor=p_actor AND x.creado_en<now()-interval '1 day' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.id_evidencia=x.id);
 INSERT INTO sgi_asesores_privado.fin_evidencias(actor,tipo,origen,nombre,mime,contenido,huella) VALUES(p_actor,p_tipo,p_origen,p_nombre,p_mime,d,encode(sha256(d),'hex')) RETURNING * INTO e;
 RETURN jsonb_build_object('id',e.id,'huella',e.huella,'nombre',e.nombre);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_registrar_v1(p_actor bigint, p_tipo text, p_origen bigint, p_cuenta bigint, p_fecha date, p_ref text, p_monto numeric, p_evidencia uuid, p_huella text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; r sgi_asesores_privado.recuperaciones%ROWTYPE; e sgi_asesores_privado.fin_evidencias%ROWTYPE; c public.fin_cuentas_financieras%ROWTYPE; asesor bigint; trabajador bigint; mon integer; cat bigint; o bigint; mov bigint; ref text; usado numeric;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.create');
 IF p_tipo IS NULL OR p_tipo NOT IN ('LIQUIDACION','RECUPERACION') OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1e12 OR scale(p_monto)>2 OR p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 OR p_ref IS NULL OR length(trim(p_ref)) NOT BETWEEN 3 AND 100 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Importe, fecha, referencia o sustento inválido.'; END IF;
 ref:=sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(p_ref);
 IF ref IS NULL OR length(ref)<3 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Referencia bancaria inválida.'; END IF;
 IF p_tipo='LIQUIDACION' THEN
  l:=sgi_asesores_privado.fin_validar_liq(p_origen); asesor:=l.id_asesor;trabajador:=l.id_trabajador;mon:=l.id_moneda;
  IF p_monto<>l.total OR p_fecha<l.hasta OR p_fecha<(l.aprobado_en AT TIME ZONE 'America/Lima')::date OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE tipo=p_tipo AND origen=p_origen AND estado<>'RECHAZADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Importe, fecha o desembolso duplicado.'; END IF;
 ELSE
  SELECT * INTO r FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=p_origen FOR UPDATE;
  IF NOT FOUND OR r.estado<>'RECUPERACION_AUTORIZADA' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Recuperación no autorizada.'; END IF;
  SELECT va.id_asesor INTO asesor FROM public.com_comisiones co JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE co.id_comision=r.id_comision;
  mon:=r.id_moneda;
  SELECT coalesce(sum(monto),0) INTO usado FROM sgi_asesores_privado.fin_operaciones WHERE tipo=p_tipo AND origen=p_origen AND estado<>'RECHAZADO';
  IF p_monto>r.monto_autorizado-usado OR p_fecha<(r.fecha_decision AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Recuperación supera saldo autorizado o fecha inválida.'; END IF;
 END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.create',asesor);
 PERFORM sgi_asesores_privado.exigir_beneficiario_distinto(p_actor,trabajador);
 SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
 IF NOT FOUND OR NOT c.activo OR c.id_moneda<>mon OR (p_tipo='LIQUIDACION' AND NOT c.permite_egresos) OR (p_tipo='RECUPERACION' AND NOT c.permite_ingresos) OR (c.fecha_apertura IS NOT NULL AND c.fecha_apertura>p_fecha) OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cuenta no habilitada para la operación.'; END IF;
 SELECT * INTO e FROM sgi_asesores_privado.fin_evidencias WHERE id=p_evidencia FOR UPDATE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion WHERE hash_pago=e.huella) OR e.actor<>p_actor OR e.tipo<>p_tipo OR e.origen<>p_origen OR e.huella IS DISTINCT FROM p_huella OR e.creado_en<now()-interval '1 day' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Evidencia no válida para esta operación.'; END IF;
 IF EXISTS(SELECT 1 FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero es USING(id_estado_movimiento_financiero) WHERE f.id_cuenta_financiera=p_cuenta AND (f.fecha_movimiento AT TIME ZONE 'America/Lima')::date=p_fecha AND sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(f.numero_operacion)=ref AND es.codigo<>'ANULADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Referencia ya registrada.'; END IF;
 SELECT id_categoria INTO STRICT cat FROM public.fin_categorias WHERE codigo=CASE p_tipo WHEN 'LIQUIDACION' THEN 'EGRESO_LIQ_ASESOR' ELSE 'INGRESO_RECUP_COMISION' END AND activo;
 INSERT INTO sgi_asesores_privado.fin_operaciones(tipo,origen,id_asesor,id_trabajador,id_moneda,id_cuenta,id_evidencia,huella_evidencia,monto,fecha_bancaria,referencia,referencia_normalizada,estado,actor,motivo)
 VALUES(p_tipo,p_origen,asesor,trabajador,mon,p_cuenta,p_evidencia,e.huella,p_monto,p_fecha,trim(p_ref),ref,'PENDIENTE',p_actor,trim(p_motivo)) RETURNING id INTO o;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro)
 VALUES(cat,p_cuenta,(SELECT id_estado_movimiento_financiero FROM public.cfg_estados_movimiento_financiero WHERE codigo='PENDIENTE'),'ASE-FIN-'||o,p_monto,p_fecha::timestamp AT TIME ZONE 'America/Lima',trim(p_ref),CASE p_tipo WHEN 'LIQUIDACION' THEN 'Liquidación LIQ-' ELSE 'Recuperación REC-' END||p_origen,left(trim(p_motivo),500),p_actor) RETURNING id_movimiento INTO mov;
 UPDATE sgi_asesores_privado.fin_operaciones SET id_movimiento=mov WHERE id=o;
 RETURN jsonb_build_object('id',o,'estado','PENDIENTE','idMovimiento',mov);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Operación o comprobante duplicado.';
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_decidir_v1(p_actor bigint, p_id bigint, p_accion text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE o sgi_asesores_privado.fin_operaciones%ROWTYPE; l sgi_asesores_privado.liquidaciones%ROWTYPE; r sgi_asesores_privado.recuperaciones%ROWTYPE; c public.fin_cuentas_financieras%ROWTYPE; destino text; estado_mov integer;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit');
 SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Operación inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit',o.id_asesor);
 PERFORM sgi_asesores_privado.exigir_beneficiario_distinto(p_actor,o.id_trabajador);
 IF o.id_trabajador IS NOT NULL THEN PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=o.id_trabajador FOR UPDATE; END IF;
 IF p_accion IS NULL OR p_accion NOT IN ('CONFIRMAR','RECHAZAR') OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_accion='CONFIRMAR' AND o.tipo='LIQUIDACION' THEN l:=sgi_asesores_privado.fin_validar_liq(o.origen);
 ELSIF o.tipo='RECUPERACION' THEN SELECT * INTO r FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=o.origen FOR UPDATE; END IF;
 SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE id=p_id FOR UPDATE;
 IF o.estado<>'PENDIENTE' OR o.actor=p_actor OR o.id_movimiento IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Requiere otro responsable y operación pendiente.'; END IF;
 destino:=CASE p_accion WHEN 'CONFIRMAR' THEN 'CONFIRMADO' ELSE 'RECHAZADO' END;
 IF p_accion='CONFIRMAR' THEN
  SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=o.id_cuenta FOR UPDATE;
  IF NOT c.activo OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<o.fecha_bancaria) OR (c.fecha_apertura IS NOT NULL AND c.fecha_apertura>o.fecha_bancaria) OR c.id_moneda<>o.id_moneda OR (o.tipo='LIQUIDACION' AND NOT c.permite_egresos) OR (o.tipo='RECUPERACION' AND NOT c.permite_ingresos) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_evidencias e WHERE e.id=o.id_evidencia AND e.huella=o.huella_evidencia AND encode(sha256(e.contenido),'hex')=e.huella) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cuenta o evidencia no válida.'; END IF;
  IF o.tipo='LIQUIDACION' AND (l.total IS DISTINCT FROM o.monto OR l.id_moneda IS DISTINCT FROM o.id_moneda OR l.id_trabajador IS DISTINCT FROM o.id_trabajador OR l.id_asesor IS DISTINCT FROM o.id_asesor) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Importe modificado.'; END IF;
  IF o.tipo='RECUPERACION' AND (r.estado<>'RECUPERACION_AUTORIZADA' OR (SELECT coalesce(sum(monto),0) FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION' AND origen=o.origen AND estado IN ('PENDIENTE','CONFIRMADO'))>r.monto_autorizado) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Recuperación no disponible.'; END IF;
 END IF;
 UPDATE sgi_asesores_privado.fin_operaciones SET estado=destino,decisor=p_actor,fecha_decision=now(),sustento_decision=trim(p_motivo) WHERE id=p_id;
 SELECT id_estado_movimiento_financiero INTO STRICT estado_mov FROM public.cfg_estados_movimiento_financiero WHERE codigo=CASE destino WHEN 'CONFIRMADO' THEN 'CONFIRMADO' ELSE 'ANULADO' END;
 UPDATE public.fin_movimientos SET id_estado_movimiento_financiero=estado_mov,
 id_usuario_confirmacion=CASE WHEN destino='CONFIRMADO' THEN p_actor END,fecha_confirmacion=CASE WHEN destino='CONFIRMADO' THEN now() END,
 id_usuario_anulacion=CASE WHEN destino='RECHAZADO' THEN p_actor END,fecha_anulacion=CASE WHEN destino='RECHAZADO' THEN now() END,motivo_anulacion=CASE WHEN destino='RECHAZADO' THEN left(trim(p_motivo),255) END,fecha_actualizacion=now()
 WHERE id_movimiento=o.id_movimiento AND id_estado_movimiento_financiero=(SELECT id_estado_movimiento_financiero FROM public.cfg_estados_movimiento_financiero WHERE codigo='PENDIENTE');
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Movimiento ya resuelto.'; END IF;
 IF destino='CONFIRMADO' AND o.tipo='LIQUIDACION' THEN
  UPDATE sgi_asesores_privado.liquidaciones SET estado='PAGADA' WHERE id_liquidacion=o.origen;
  UPDATE public.com_comisiones co SET id_estado_comision=(SELECT id_estado_comision FROM public.cfg_estados_comision WHERE codigo='PAGADA'),fecha_pago=now(),id_usuario_pago=p_actor,fecha_actualizacion=now()
  FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=o.origen AND x.tipo='COMISION' AND x.activo AND x.origen=co.id_comision;
  INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(o.origen,'PAGADA','Movimiento ASE-FIN-'||o.id||' confirmado. '||trim(p_motivo),p_actor);
 END IF;
 RETURN jsonb_build_object('id',o.id,'estado',destino,'idMovimiento',o.id_movimiento);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_listar_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.view');
 RETURN jsonb_build_object(
 'cuentas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_cuenta_financiera,'nombre',c.nombre,'idMoneda',c.id_moneda,'moneda',trim(m.codigo),'egresos',c.permite_egresos,'ingresos',c.permite_ingresos) ORDER BY c.nombre) FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.activo),'[]'),
 'liquidaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id_liquidacion,'idTrabajador',l.id_trabajador,'tipoBeneficiario',CASE WHEN l.id_trabajador IS NOT NULL THEN 'TRABAJADOR' ELSE 'ASESOR' END,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'periodo',l.periodo,'hasta',l.hasta,'idMoneda',l.id_moneda,'moneda',trim(m.codigo),'total',l.total,'estado',l.estado,'sueldo',l.snapshot->'sueldo','comisiones',l.snapshot->'comisiones','bonos',l.snapshot->'bonos','descuentos',l.snapshot->'descuentos','pendiente',EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion AND o.estado='PENDIENTE')) ORDER BY l.id_liquidacion DESC) FROM sgi_asesores_privado.liquidaciones l LEFT JOIN public.com_asesores a ON a.id_asesor=l.id_asesor LEFT JOIN public.rrhh_trabajadores w ON w.id_trabajador=l.id_trabajador JOIN public.core_personas p ON p.id_persona=coalesce(a.id_persona,w.id_persona) JOIN public.cfg_monedas m ON m.id_moneda=l.id_moneda WHERE l.estado IN ('APROBADA','OBSERVADA','PAGADA','LIQUIDADA_SIN_PAGO')),'[]'),
 'recuperaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id_recuperacion,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'codigo',co.codigo,'idMoneda',r.id_moneda,'moneda',trim(m.codigo),'autorizado',r.monto_autorizado,'cobrado',s.cobrado,'reservado',s.reservado,'disponible',r.monto_autorizado-s.cobrado-s.reservado) ORDER BY r.id_recuperacion DESC) FROM sgi_asesores_privado.recuperaciones r JOIN public.com_comisiones co USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=r.id_moneda CROSS JOIN LATERAL(SELECT coalesce(sum(o.monto) FILTER(WHERE o.estado='CONFIRMADO'),0) cobrado,coalesce(sum(o.monto) FILTER(WHERE o.estado='PENDIENTE'),0) reservado FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='RECUPERACION' AND o.origen=r.id_recuperacion)s WHERE r.estado='RECUPERACION_AUTORIZADA'),'[]'),
 'operaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',o.id,'tipo',o.tipo,'origen',o.origen,'idTrabajador',o.id_trabajador,'tipoBeneficiario',CASE WHEN o.id_trabajador IS NOT NULL THEN 'TRABAJADOR' ELSE 'ASESOR' END,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'cuenta',c.nombre,'moneda',trim(m.codigo),'monto',o.monto,'fecha',o.fecha_bancaria,'referencia',o.referencia,'estado',o.estado,'registro',sgi_asesores_privado.nombre_actor(o.actor),'decision',sgi_asesores_privado.nombre_actor(o.decisor),'sustento',o.sustento_decision,'evidencia',e.nombre) ORDER BY o.id DESC) FROM sgi_asesores_privado.fin_operaciones o LEFT JOIN public.com_asesores a ON a.id_asesor=o.id_asesor LEFT JOIN public.rrhh_trabajadores w ON w.id_trabajador=o.id_trabajador JOIN public.core_personas p ON p.id_persona=coalesce(a.id_persona,w.id_persona) JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=o.id_cuenta JOIN public.cfg_monedas m ON m.id_moneda=o.id_moneda JOIN sgi_asesores_privado.fin_evidencias e ON e.id=o.id_evidencia),'[]'));
END $function$;


CREATE OR REPLACE FUNCTION public.sp_rrhh_liquidaciones_listar_v1(p_actor bigint,p_periodo date) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL); PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 RETURN jsonb_build_object('trabajadores',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id_trabajador,'nombre',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) ORDER BY p.nombres,w.id_trabajador) FROM public.rrhh_trabajadores w JOIN public.core_personas p USING(id_persona) WHERE sgi_asesores_privado.trabajador_liquidacion_general(w.id_trabajador) AND w.fecha_ingreso<=sgi_asesores_privado.fin_quincena(p_periodo) AND (w.fecha_cese IS NULL OR w.fecha_cese>=p_periodo)),'[]'),
 'monedas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id_moneda,'codigo',trim(codigo))) FROM public.cfg_monedas WHERE activo AND trim(codigo)='PEN'),'[]'),
 'bonos',coalesce((SELECT jsonb_agg(to_jsonb(b)||jsonb_build_object('cumple',b.anulado_en IS NULL,'avance',0,'responsable',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) ORDER BY b.id_bono DESC) FROM sgi_asesores_privado.bonos b LEFT JOIN public.seg_usuarios u ON u.id_usuario=b.actor LEFT JOIN public.core_personas p ON p.id_persona=u.id_persona WHERE b.id_trabajador IS NOT NULL AND b.periodo=p_periodo),'[]'),
 'liquidaciones',coalesce((SELECT jsonb_agg(to_jsonb(l)||jsonb_build_object('revisadoNombre',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'aprobadoNombre',sgi_asesores_privado.nombre_actor(l.aprobado_por),'eventos',(SELECT coalesce(jsonb_agg(to_jsonb(e)||jsonb_build_object('responsable',sgi_asesores_privado.nombre_actor(e.actor)) ORDER BY e.id),'[]') FROM sgi_asesores_privado.liquidacion_eventos e WHERE e.id_liquidacion=l.id_liquidacion)) ORDER BY l.id_liquidacion DESC) FROM sgi_asesores_privado.liquidaciones l LEFT JOIN public.seg_usuarios u ON u.id_usuario=l.revisado_por LEFT JOIN public.core_personas p ON p.id_persona=u.id_persona WHERE l.id_trabajador IS NOT NULL AND l.periodo=p_periodo),'[]'));
END $$;

-- Impedir cambios de fuente en periodos pagados o con un egreso en revisión.
-- En revisiones abiertas el cambio invalida la huella y la aprobación.
CREATE FUNCTION sgi_asesores_privado.proteger_periodo_general(p_trabajador bigint,p_desde date,p_hasta date,p_motivo text) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE l bigint;
BEGIN
 IF p_trabajador IS NULL OR p_desde IS NULL THEN RETURN; END IF;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_trabajador=p_trabajador AND hasta>=p_desde AND (p_hasta IS NULL OR periodo<=p_hasta) AND estado<>'ANULADA') THEN
  -- Serializar incluso si aún no existe la liquidación.
  PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 ELSE
  PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones q WHERE q.id_trabajador=p_trabajador AND q.hasta>=p_desde AND (p_hasta IS NULL OR q.periodo<=p_hasta)
 AND (q.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO') OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=q.id_liquidacion AND o.estado='PENDIENTE'))) THEN
  RAISE EXCEPTION 'ASESOR_CONFLICTO|Periodo cerrado o con egreso pendiente; regularizar por separado.';
 END IF;
 FOR l IN UPDATE sgi_asesores_privado.liquidaciones SET estado='OBSERVADA' WHERE id_trabajador=p_trabajador AND hasta>=p_desde AND (p_hasta IS NULL OR periodo<=p_hasta) AND estado IN ('REVISADA','APROBADA') RETURNING id_liquidacion LOOP
  INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo) VALUES(l,'OBSERVADA',p_motivo);
 END LOOP;
END $$;
CREATE FUNCTION sgi_asesores_privado.guard_fuente_general() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE w bigint; d date; h date; anterior jsonb; siguiente jsonb; j jsonb; k text; fin_anterior date; fin_siguiente date;
BEGIN
 IF TG_OP<>'INSERT' THEN anterior:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN siguiente:=to_jsonb(NEW); END IF;
 IF TG_OP='UPDATE' AND anterior IS NOT DISTINCT FROM siguiente THEN RETURN NEW; END IF;
 -- Solo personal no comercial: conservar orden de bloqueos y reglas históricas de asesores.
 w:=coalesce((siguiente->>'id_trabajador')::bigint,(anterior->>'id_trabajador')::bigint);
 IF w IS NULL OR NOT sgi_asesores_privado.trabajador_liquidacion_general(w) THEN IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND anterior->>'id_trabajador' IS DISTINCT FROM siguiente->>'id_trabajador' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La fuente no puede cambiar de trabajador.'; END IF;
 IF TG_TABLE_NAME='contratos' THEN
  IF TG_OP='UPDATE' THEN
   fin_anterior:=least(coalesce((anterior->>'fecha_fin')::date,'infinity'::date),coalesce((anterior->>'fecha_terminacion')::date-1,'infinity'::date));
   fin_siguiente:=least(coalesce((siguiente->>'fecha_fin')::date,'infinity'::date),coalesce((siguiente->>'fecha_terminacion')::date-1,'infinity'::date));
   IF anterior->>'fecha_inicio' IS DISTINCT FROM siguiente->>'fecha_inicio' THEN
    d:=least((anterior->>'fecha_inicio')::date,(siguiente->>'fecha_inicio')::date); h:=greatest((anterior->>'fecha_inicio')::date,(siguiente->>'fecha_inicio')::date)-1;
    PERFORM sgi_asesores_privado.proteger_periodo_general(w,d,h,'Cambio de inicio contractual');
   END IF;
   IF fin_anterior IS DISTINCT FROM fin_siguiente THEN
    d:=least(fin_anterior,fin_siguiente)+1; h:=greatest(fin_anterior,fin_siguiente);
    PERFORM sgi_asesores_privado.proteger_periodo_general(w,d,h,'Cambio de cobertura contractual');
   END IF;
  ELSE
   j:=coalesce(siguiente,anterior);
   PERFORM sgi_asesores_privado.proteger_periodo_general(w,(j->>'fecha_inicio')::date,least(coalesce((j->>'fecha_fin')::date,'infinity'::date),coalesce((j->>'fecha_terminacion')::date-1,'infinity'::date)),'Cambio de contrato');
  END IF;
 ELSIF TG_TABLE_NAME IN ('condiciones_laborales','jornadas') THEN
  d:=least((anterior->>'desde')::date,(siguiente->>'desde')::date);
  PERFORM sgi_asesores_privado.proteger_periodo_general(w,d,NULL,'Cambio de condición o jornada');
 ELSE
  FOR j IN SELECT value FROM jsonb_array_elements(jsonb_build_array(anterior,siguiente)) WHERE value<>'null'::jsonb LOOP
   d:=(j->>'fecha')::date;
   PERFORM sgi_asesores_privado.proteger_periodo_general(w,d,d,'Cambio de asistencia o incidencia laboral');
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
DROP TRIGGER trg_rrhh_liq_asistencia ON sgi_asesores_privado.asistencias;
DROP TRIGGER trg_rrhh_liq_incidencia ON sgi_asesores_privado.incidencias_laborales;
DROP TRIGGER trg_rrhh_liq_marcacion ON sgi_asesores_privado.marcaciones_asistencia;
CREATE TRIGGER trg_rrhh_guard_asistencia BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();
CREATE TRIGGER trg_rrhh_guard_incidencia BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.incidencias_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();
CREATE TRIGGER trg_rrhh_guard_marcacion BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.marcaciones_asistencia FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();
CREATE TRIGGER trg_rrhh_guard_condicion BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.condiciones_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();
CREATE TRIGGER trg_rrhh_guard_jornada BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.jornadas FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();
CREATE TRIGGER trg_rrhh_guard_contrato BEFORE INSERT OR UPDATE OR DELETE ON rrhh_contratos_privado.contratos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_fuente_general();

-- Respetar la categoría reservada y su trazabilidad histórica; ampliar su etiqueta.
UPDATE public.fin_categorias SET nombre='Liquidación de remuneraciones' WHERE codigo='EGRESO_LIQ_ASESOR';
-- En el historial general, distinguir sueldo/honorarios y bonos no comerciales.
DO $hist$
DECLARE d text;
BEGIN
 IF to_regprocedure('sgi_finanzas_privado.sp_fin_historial_financiero_v4(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean)') IS NOT NULL THEN
  d:=pg_get_functiondef('sgi_finanzas_privado.sp_fin_historial_financiero_v4(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean)'::regprocedure);
  IF strpos(d,$a$('Sueldos de asesores',(l.snapshot->>'sueldo')$a$)=0 OR strpos(d,$a$('Bonificaciones a asesores',(l.snapshot->>'bonos')$a$)=0 THEN RAISE EXCEPTION 'RRHH_HISTORIAL_ANCLA'; END IF;
  EXECUTE replace(replace(d,$a$('Sueldos de asesores',(l.snapshot->>'sueldo')$a$,$a$(CASE WHEN l.id_trabajador IS NULL THEN 'Sueldos de asesores' ELSE 'Remuneraciones del personal' END,(l.snapshot->>'sueldo')$a$),$a$('Bonificaciones a asesores',(l.snapshot->>'bonos')$a$,$a$(CASE WHEN l.id_trabajador IS NULL THEN 'Bonificaciones a asesores' ELSE 'Bonificaciones del personal' END,(l.snapshot->>'bonos')$a$);
 END IF;
END $hist$;

REVOKE ALL ON FUNCTION sgi_asesores_privado.exigir_beneficiario_distinto(bigint,bigint),sgi_asesores_privado.proteger_periodo_general(bigint,date,date,text),sgi_asesores_privado.guard_fuente_general() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_liquidacion_decidir_v1(bigint,bigint,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_liquidacion_decidir_v1(bigint,bigint,text,text,text) TO sigi_app_user,sgi_backend_user;
-- Los RPC financieros conservan los grants previos en producción; explícitos para instalaciones nuevas.
REVOKE ALL ON FUNCTION public.sp_asesores_fin_registrar_v1(bigint,text,bigint,bigint,date,text,numeric,uuid,text,text),public.sp_asesores_fin_decidir_v1(bigint,bigint,text,text),public.sp_asesores_fin_listar_v1(bigint),public.sp_asesores_fin_evidencia_v1(bigint,text,bigint,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_fin_registrar_v1(bigint,text,bigint,bigint,date,text,numeric,uuid,text,text),public.sp_asesores_fin_decidir_v1(bigint,bigint,text,text),public.sp_asesores_fin_listar_v1(bigint),public.sp_asesores_fin_evidencia_v1(bigint,text,bigint,text,text,text) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_asesores_privado.fin_validar_liq(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
