-- Bloque 6: registro de transferencias ya efectuadas, no ejecuta transferencias bancarias.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR','ASESOR_JORNADA','ASESOR_ASISTENCIA','ASESOR_JUSTIFICAR','ASESOR_BONO','ASESOR_BONO_ANULAR','ASESOR_LIQ_REVISAR','ASESOR_LIQ_APROBAR','ASESOR_LIQ_ANULAR','ASESOR_FIN_REGISTRAR','ASESOR_FIN_CONFIRMAR','ASESOR_FIN_RECHAZAR','ASESOR_FIN_CUENTA'));
ALTER TABLE sgi_asesores_privado.liquidaciones DROP CONSTRAINT liquidaciones_estado_check;
ALTER TABLE sgi_asesores_privado.liquidaciones ADD CONSTRAINT liquidaciones_estado_check CHECK(estado IN ('REVISADA','APROBADA','OBSERVADA','ANULADA','PAGADA','LIQUIDADA_SIN_PAGO'));
INSERT INTO public.fin_categorias(id_tipo_movimiento_financiero,codigo,nombre)
SELECT id_tipo_movimiento_financiero,'EGRESO_LIQ_ASESOR','Liquidación de asesores' FROM public.cfg_tipos_movimiento_financiero WHERE codigo='EGRESO'
ON CONFLICT(codigo) DO NOTHING;
INSERT INTO public.fin_categorias(id_tipo_movimiento_financiero,codigo,nombre)
SELECT id_tipo_movimiento_financiero,'INGRESO_RECUP_COMISION','Recuperación de comisiones' FROM public.cfg_tipos_movimiento_financiero WHERE codigo='INGRESO'
ON CONFLICT(codigo) DO NOTHING;

-- Evidencia privada y de tamaño acotado. No se devuelve el archivo al listar.
CREATE TABLE sgi_asesores_privado.fin_evidencias (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 tipo text NOT NULL CHECK(tipo IN ('LIQUIDACION','RECUPERACION')),
 origen bigint NOT NULL,
 nombre text NOT NULL CHECK(length(nombre) BETWEEN 1 AND 180),
 mime text NOT NULL CHECK(mime IN ('application/pdf','image/jpeg','image/png')),
 contenido bytea NOT NULL CHECK(octet_length(contenido) BETWEEN 8 AND 1048576),
 huella text NOT NULL,
 creado_en timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE sgi_asesores_privado.fin_operaciones (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tipo text NOT NULL CHECK(tipo IN ('LIQUIDACION','RECUPERACION')),
 origen bigint NOT NULL,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 id_cuenta bigint NOT NULL REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 id_evidencia uuid NOT NULL UNIQUE REFERENCES sgi_asesores_privado.fin_evidencias(id),
 huella_evidencia text NOT NULL,
 monto numeric(14,2) NOT NULL CHECK(monto>0),
 fecha_bancaria date NOT NULL,
 referencia text NOT NULL CHECK(length(referencia) BETWEEN 3 AND 100),
 referencia_normalizada text NOT NULL,
 estado text NOT NULL CHECK(estado IN ('PENDIENTE','CONFIRMADO','RECHAZADO')),
 id_movimiento bigint UNIQUE REFERENCES public.fin_movimientos(id_movimiento),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha_registro timestamptz NOT NULL DEFAULT now(),
 motivo text NOT NULL,
 decisor bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha_decision timestamptz,
 sustento_decision text,
 CHECK((estado='PENDIENTE' AND decisor IS NULL AND fecha_decision IS NULL AND sustento_decision IS NULL) OR (estado<>'PENDIENTE' AND decisor IS NOT NULL AND decisor<>actor AND fecha_decision IS NOT NULL AND sustento_decision IS NOT NULL))
);
CREATE UNIQUE INDEX fin_liq_activa ON sgi_asesores_privado.fin_operaciones(origen) WHERE tipo='LIQUIDACION' AND estado<>'RECHAZADO';
CREATE UNIQUE INDEX fin_ref_activa ON sgi_asesores_privado.fin_operaciones(id_cuenta,fecha_bancaria,referencia_normalizada) WHERE estado<>'RECHAZADO';
CREATE UNIQUE INDEX fin_hash_activa ON sgi_asesores_privado.fin_operaciones(huella_evidencia) WHERE estado<>'RECHAZADO';
CREATE TABLE sgi_asesores_privado.fin_cuentas_eventos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_cuenta bigint NOT NULL REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 anterior boolean NOT NULL,nuevo boolean NOT NULL,actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL,fecha timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_asesores_privado.fin_evidencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.fin_operaciones ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.fin_cuentas_eventos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.fin_evidencias,sgi_asesores_privado.fin_operaciones,sgi_asesores_privado.fin_cuentas_eventos FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_cuenta_v1(p_actor bigint,p_cuenta bigint,p_habilitar boolean,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c public.fin_cuentas_financieras%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit');
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
 IF NOT FOUND OR NOT c.activo OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<(now() AT TIME ZONE 'America/Lima')::date) OR p_habilitar IS NULL OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Cuenta o sustento inválido.'; END IF;
 IF c.permite_egresos=p_habilitar THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin cambio de autorización.'; END IF;
 IF NOT p_habilitar AND EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE id_cuenta=p_cuenta AND tipo='LIQUIDACION' AND estado='PENDIENTE') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existen desembolsos pendientes.'; END IF;
 UPDATE public.fin_cuentas_financieras SET permite_egresos=p_habilitar,fecha_actualizacion=now() WHERE id_cuenta_financiera=p_cuenta;
 INSERT INTO sgi_asesores_privado.fin_cuentas_eventos(id_cuenta,anterior,nuevo,actor,motivo) VALUES(p_cuenta,c.permite_egresos,p_habilitar,p_actor,trim(p_motivo));
 RETURN jsonb_build_object('idCuenta',p_cuenta,'permiteEgresos',p_habilitar);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_fin_evidencia_v1(p_actor bigint,p_tipo text,p_origen bigint,p_nombre text,p_mime text,p_base64 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE d bytea; e sgi_asesores_privado.fin_evidencias%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.create');
 IF p_tipo IS NULL OR p_tipo NOT IN ('LIQUIDACION','RECUPERACION') OR p_origen IS NULL OR p_nombre IS NULL OR length(p_nombre) NOT BETWEEN 1 AND 180 OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png') OR p_base64 IS NULL OR length(p_base64)>1398104 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Evidencia inválida (máximo 1 MB).'; END IF;
 IF (p_tipo='LIQUIDACION' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_origen AND estado='APROBADA' AND total>0)) OR (p_tipo='RECUPERACION' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=p_origen AND estado='RECUPERACION_AUTORIZADA')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Origen no disponible.'; END IF;
 BEGIN d:=decode(p_base64,'base64'); EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Archivo inválido.'; END;
 IF octet_length(d) NOT BETWEEN 8 AND 1048576 OR NOT (CASE p_mime WHEN 'application/pdf' THEN substring(d from 1 for 5)=decode('255044462d','hex') WHEN 'image/jpeg' THEN substring(d from 1 for 3)=decode('ffd8ff','hex') WHEN 'image/png' THEN substring(d from 1 for 8)=decode('89504e470d0a1a0a','hex') ELSE false END) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|El contenido no coincide con el formato.'; END IF;
 DELETE FROM sgi_asesores_privado.fin_evidencias x WHERE x.actor=p_actor AND x.creado_en<now()-interval '1 day' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.id_evidencia=x.id);
 INSERT INTO sgi_asesores_privado.fin_evidencias(actor,tipo,origen,nombre,mime,contenido,huella) VALUES(p_actor,p_tipo,p_origen,p_nombre,p_mime,d,encode(sha256(d),'hex')) RETURNING * INTO e;
 RETURN jsonb_build_object('id',e.id,'huella',e.huella,'nombre',e.nombre);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_fin_evidencia_leer_v1(p_actor bigint,p_id bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.view');
 SELECT jsonb_build_object('nombre',e.nombre,'mime',e.mime,'base64',encode(e.contenido,'base64')) INTO r FROM sgi_asesores_privado.fin_operaciones o JOIN sgi_asesores_privado.fin_evidencias e ON e.id=o.id_evidencia WHERE o.id=p_id AND e.huella=o.huella_evidencia AND encode(sha256(e.contenido),'hex')=e.huella;
 IF r IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Evidencia inexistente o inconsistente.'; END IF;
 RETURN r;
END $$;
-- Lock sources before finalizing. Deadlocks fail closed; retry requires a fresh authorization.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.fin_validar_liq(p_id bigint) RETURNS sgi_asesores_privado.liquidaciones
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; datos jsonb;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación inexistente.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=l.id_asesor FOR UPDATE;
 PERFORM 1 FROM public.ven_ventas v WHERE v.id_venta IN (
 SELECT (x.detalle->>'venta')::bigint FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo='COMISION'
 UNION SELECT (z->>'id')::bigint FROM sgi_asesores_privado.liquidacion_conceptos x CROSS JOIN LATERAL jsonb_array_elements(coalesce(x.detalle->'ventas','[]')) z WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo='BONO') ORDER BY v.id_venta FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF l.estado<>'APROBADA' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación no disponible para pagar.'; END IF;
 datos:=sgi_asesores_privado.preliquidar(l.id_asesor,l.periodo,l.id_liquidacion);
 IF NOT coalesce((datos->>'listo')::boolean,false) OR datos->>'huella' IS DISTINCT FROM l.huella OR l.total IS DISTINCT FROM (datos->>'total')::numeric THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La liquidación cambió; requiere rectificación.'; END IF;
 RETURN l;
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_fin_registrar_v1(p_actor bigint,p_tipo text,p_origen bigint,p_cuenta bigint,p_fecha date,p_ref text,p_monto numeric,p_evidencia uuid,p_huella text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; r sgi_asesores_privado.recuperaciones%ROWTYPE; e sgi_asesores_privado.fin_evidencias%ROWTYPE; c public.fin_cuentas_financieras%ROWTYPE; asesor bigint; mon integer; cat bigint; o bigint; mov bigint; ref text; usado numeric;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.create');
 IF p_tipo IS NULL OR p_tipo NOT IN ('LIQUIDACION','RECUPERACION') OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1e12 OR scale(p_monto)>2 OR p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 OR p_ref IS NULL OR length(trim(p_ref)) NOT BETWEEN 3 AND 100 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Importe, fecha, referencia o sustento inválido.'; END IF;
 ref:=sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(p_ref);
 IF ref IS NULL OR length(ref)<3 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Referencia bancaria inválida.'; END IF;
 IF p_tipo='LIQUIDACION' THEN
  l:=sgi_asesores_privado.fin_validar_liq(p_origen); asesor:=l.id_asesor;mon:=l.id_moneda;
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
 SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
 IF NOT FOUND OR NOT c.activo OR c.id_moneda<>mon OR (p_tipo='LIQUIDACION' AND NOT c.permite_egresos) OR (p_tipo='RECUPERACION' AND NOT c.permite_ingresos) OR (c.fecha_apertura IS NOT NULL AND c.fecha_apertura>p_fecha) OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cuenta no habilitada para la operación.'; END IF;
 SELECT * INTO e FROM sgi_asesores_privado.fin_evidencias WHERE id=p_evidencia FOR UPDATE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion WHERE hash_pago=e.huella) OR e.actor<>p_actor OR e.tipo<>p_tipo OR e.origen<>p_origen OR e.huella IS DISTINCT FROM p_huella OR e.creado_en<now()-interval '1 day' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Evidencia no válida para esta operación.'; END IF;
 IF EXISTS(SELECT 1 FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero es USING(id_estado_movimiento_financiero) WHERE f.id_cuenta_financiera=p_cuenta AND (f.fecha_movimiento AT TIME ZONE 'America/Lima')::date=p_fecha AND sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(f.numero_operacion)=ref AND es.codigo<>'ANULADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Referencia ya registrada.'; END IF;
 SELECT id_categoria INTO STRICT cat FROM public.fin_categorias WHERE codigo=CASE p_tipo WHEN 'LIQUIDACION' THEN 'EGRESO_LIQ_ASESOR' ELSE 'INGRESO_RECUP_COMISION' END AND activo;
 INSERT INTO sgi_asesores_privado.fin_operaciones(tipo,origen,id_asesor,id_moneda,id_cuenta,id_evidencia,huella_evidencia,monto,fecha_bancaria,referencia,referencia_normalizada,estado,actor,motivo)
 VALUES(p_tipo,p_origen,asesor,mon,p_cuenta,p_evidencia,e.huella,p_monto,p_fecha,trim(p_ref),ref,'PENDIENTE',p_actor,trim(p_motivo)) RETURNING id INTO o;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro)
 VALUES(cat,p_cuenta,(SELECT id_estado_movimiento_financiero FROM public.cfg_estados_movimiento_financiero WHERE codigo='PENDIENTE'),'ASE-FIN-'||o,p_monto,p_fecha::timestamp AT TIME ZONE 'America/Lima',trim(p_ref),CASE p_tipo WHEN 'LIQUIDACION' THEN 'Liquidación LIQ-' ELSE 'Recuperación REC-' END||p_origen,left(trim(p_motivo),500),p_actor) RETURNING id_movimiento INTO mov;
 UPDATE sgi_asesores_privado.fin_operaciones SET id_movimiento=mov WHERE id=o;
 RETURN jsonb_build_object('id',o,'estado','PENDIENTE','idMovimiento',mov);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Operación o comprobante duplicado.';
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_fin_decidir_v1(p_actor bigint,p_id bigint,p_accion text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE o sgi_asesores_privado.fin_operaciones%ROWTYPE; l sgi_asesores_privado.liquidaciones%ROWTYPE; r sgi_asesores_privado.recuperaciones%ROWTYPE; c public.fin_cuentas_financieras%ROWTYPE; destino text; estado_mov integer;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit');
 SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Operación inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit',o.id_asesor);
 IF p_accion IS NULL OR p_accion NOT IN ('CONFIRMAR','RECHAZAR') OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_accion='CONFIRMAR' AND o.tipo='LIQUIDACION' THEN l:=sgi_asesores_privado.fin_validar_liq(o.origen);
 ELSIF o.tipo='RECUPERACION' THEN SELECT * INTO r FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=o.origen FOR UPDATE; END IF;
 SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE id=p_id FOR UPDATE;
 IF o.estado<>'PENDIENTE' OR o.actor=p_actor OR o.id_movimiento IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Requiere otro responsable y operación pendiente.'; END IF;
 destino:=CASE p_accion WHEN 'CONFIRMAR' THEN 'CONFIRMADO' ELSE 'RECHAZADO' END;
 IF p_accion='CONFIRMAR' THEN
  SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=o.id_cuenta FOR UPDATE;
  IF NOT c.activo OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<o.fecha_bancaria) OR (c.fecha_apertura IS NOT NULL AND c.fecha_apertura>o.fecha_bancaria) OR c.id_moneda<>o.id_moneda OR (o.tipo='LIQUIDACION' AND NOT c.permite_egresos) OR (o.tipo='RECUPERACION' AND NOT c.permite_ingresos) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_evidencias e WHERE e.id=o.id_evidencia AND e.huella=o.huella_evidencia AND encode(sha256(e.contenido),'hex')=e.huella) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cuenta o evidencia no válida.'; END IF;
  IF o.tipo='LIQUIDACION' AND l.total<>o.monto THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Importe modificado.'; END IF;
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
END $$;

-- No anular una liquidación con evidencia financiera pendiente; resolver primero en Finanzas.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_liq_finanzas() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF OLD.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación cerrada e inmutable.'; END IF;
 IF NEW.estado='ANULADA' AND EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE tipo='LIQUIDACION' AND origen=OLD.id_liquidacion AND estado<>'RECHAZADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Resolver primero el registro financiero.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_liq_finanzas BEFORE UPDATE ON sgi_asesores_privado.liquidaciones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_liq_finanzas();

-- A reserved financial category can only be written through the matching private operation.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_mov_asesor() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE cat text; anterior text; o sgi_asesores_privado.fin_operaciones%ROWTYPE; esperado text;
BEGIN
 IF TG_OP<>'INSERT' THEN
  SELECT codigo INTO anterior FROM public.fin_categorias WHERE id_categoria=OLD.id_categoria;
  IF anterior IN ('EGRESO_LIQ_ASESOR','INGRESO_RECUP_COMISION') THEN
   IF TG_OP='DELETE' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Movimiento histórico protegido.'; END IF;
   SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE id_movimiento=OLD.id_movimiento;
   SELECT codigo INTO esperado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=OLD.id_estado_movimiento_financiero;
   IF o.id IS NULL OR esperado<>'PENDIENTE' OR o.estado='PENDIENTE' OR (to_jsonb(NEW)-ARRAY['id_estado_movimiento_financiero','id_usuario_confirmacion','fecha_confirmacion','id_usuario_anulacion','fecha_anulacion','motivo_anulacion','fecha_actualizacion']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['id_estado_movimiento_financiero','id_usuario_confirmacion','fecha_confirmacion','id_usuario_anulacion','fecha_anulacion','motivo_anulacion','fecha_actualizacion']) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Movimiento histórico protegido.'; END IF;
   SELECT codigo INTO esperado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=NEW.id_estado_movimiento_financiero;
   IF esperado IS DISTINCT FROM (CASE o.estado WHEN 'CONFIRMADO' THEN 'CONFIRMADO' WHEN 'RECHAZADO' THEN 'ANULADO' END) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Estado financiero no autorizado.'; END IF;
   RETURN NEW;
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 SELECT codigo INTO cat FROM public.fin_categorias WHERE id_categoria=NEW.id_categoria;
 IF cat IN ('EGRESO_LIQ_ASESOR','INGRESO_RECUP_COMISION') THEN
  IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Categoría reservada.'; END IF;
  SELECT * INTO o FROM sgi_asesores_privado.fin_operaciones WHERE 'ASE-FIN-'||id=NEW.codigo AND id_movimiento IS NULL AND estado='PENDIENTE';
  SELECT codigo INTO esperado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=NEW.id_estado_movimiento_financiero;
  IF o.id IS NULL OR esperado<>'PENDIENTE' OR cat<>(CASE o.tipo WHEN 'LIQUIDACION' THEN 'EGRESO_LIQ_ASESOR' ELSE 'INGRESO_RECUP_COMISION' END) OR NEW.monto<>o.monto OR NEW.id_cuenta_financiera<>o.id_cuenta OR NEW.id_pago IS NOT NULL OR NEW.id_comision IS NOT NULL OR NEW.numero_operacion IS DISTINCT FROM o.referencia OR NEW.id_usuario_registro IS DISTINCT FROM o.actor THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Movimiento reservado sin operación autorizada.'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_mov_asesor BEFORE INSERT OR UPDATE OR DELETE ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_mov_asesor();

CREATE OR REPLACE FUNCTION public.sp_asesores_fin_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.view');
 RETURN jsonb_build_object(
 'cuentas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_cuenta_financiera,'nombre',c.nombre,'idMoneda',c.id_moneda,'moneda',trim(m.codigo),'egresos',c.permite_egresos,'ingresos',c.permite_ingresos) ORDER BY c.nombre) FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.activo),'[]'),
 'liquidaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id_liquidacion,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'periodo',l.periodo,'hasta',l.hasta,'idMoneda',l.id_moneda,'moneda',trim(m.codigo),'total',l.total,'estado',l.estado,'sueldo',l.snapshot->'sueldo','comisiones',l.snapshot->'comisiones','bonos',l.snapshot->'bonos','descuentos',l.snapshot->'descuentos','pendiente',EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion AND o.estado='PENDIENTE')) ORDER BY l.id_liquidacion DESC) FROM sgi_asesores_privado.liquidaciones l JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=l.id_moneda WHERE l.estado IN ('APROBADA','OBSERVADA','PAGADA','LIQUIDADA_SIN_PAGO')),'[]'),
 'recuperaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id_recuperacion,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'codigo',co.codigo,'idMoneda',r.id_moneda,'moneda',trim(m.codigo),'autorizado',r.monto_autorizado,'cobrado',s.cobrado,'reservado',s.reservado,'disponible',r.monto_autorizado-s.cobrado-s.reservado) ORDER BY r.id_recuperacion DESC) FROM sgi_asesores_privado.recuperaciones r JOIN public.com_comisiones co USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=r.id_moneda CROSS JOIN LATERAL(SELECT coalesce(sum(o.monto) FILTER(WHERE o.estado='CONFIRMADO'),0) cobrado,coalesce(sum(o.monto) FILTER(WHERE o.estado='PENDIENTE'),0) reservado FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='RECUPERACION' AND o.origen=r.id_recuperacion)s WHERE r.estado='RECUPERACION_AUTORIZADA'),'[]'),
 'operaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',o.id,'tipo',o.tipo,'origen',o.origen,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'cuenta',c.nombre,'moneda',trim(m.codigo),'monto',o.monto,'fecha',o.fecha_bancaria,'referencia',o.referencia,'estado',o.estado,'registro',sgi_asesores_privado.nombre_actor(o.actor),'decision',sgi_asesores_privado.nombre_actor(o.decisor),'sustento',o.sustento_decision,'evidencia',e.nombre) ORDER BY o.id DESC) FROM sgi_asesores_privado.fin_operaciones o JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=o.id_cuenta JOIN public.cfg_monedas m ON m.id_moneda=o.id_moneda JOIN sgi_asesores_privado.fin_evidencias e ON e.id=o.id_evidencia),'[]'));
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_asesores_fin_cuenta_v1(bigint,bigint,boolean,text),public.sp_asesores_fin_evidencia_v1(bigint,text,bigint,text,text,text),public.sp_asesores_fin_evidencia_leer_v1(bigint,bigint),public.sp_asesores_fin_registrar_v1(bigint,text,bigint,bigint,date,text,numeric,uuid,text,text),public.sp_asesores_fin_decidir_v1(bigint,bigint,text,text),public.sp_asesores_fin_listar_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_fin_cuenta_v1(bigint,bigint,boolean,text),public.sp_asesores_fin_evidencia_v1(bigint,text,bigint,text,text,text),public.sp_asesores_fin_evidencia_leer_v1(bigint,bigint),public.sp_asesores_fin_registrar_v1(bigint,text,bigint,bigint,date,text,numeric,uuid,text,text),public.sp_asesores_fin_decidir_v1(bigint,bigint,text,text),public.sp_asesores_fin_listar_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Integración con fuente de verdad del historial financiero y conciliación de referencias.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.desembolso_comision(p_comision bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
 WITH directo(d) AS (SELECT jsonb_build_object('confirmado',coalesce(sum(f.monto) FILTER(WHERE e.codigo='CONFIRMADO' AND t.codigo='EGRESO' AND f.fecha_confirmacion IS NOT NULL AND f.id_usuario_confirmacion IS NOT NULL AND cf.id_moneda=c.id_moneda),0),
 'pendientes',count(*) FILTER(WHERE e.codigo='PENDIENTE'),
 'inconsistentes',count(*) FILTER(WHERE e.codigo='CONFIRMADO' AND (t.codigo IS DISTINCT FROM 'EGRESO' OR f.fecha_confirmacion IS NULL OR f.id_usuario_confirmacion IS NULL OR cf.id_moneda IS DISTINCT FROM c.id_moneda)))
 FROM public.com_comisiones c LEFT JOIN public.fin_movimientos f USING(id_comision)
 LEFT JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero)
 LEFT JOIN public.fin_categorias cat USING(id_categoria) LEFT JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 LEFT JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera)
 WHERE c.id_comision=p_comision), consolidado AS (
 SELECT coalesce(sum(x.importe) FILTER(WHERE o.estado='CONFIRMADO' AND em.codigo='CONFIRMADO' AND l.estado='PAGADA' AND f.monto=o.monto AND f.fecha_confirmacion IS NOT NULL AND cf.id_moneda=o.id_moneda),0) confirmado,
 count(*) FILTER(WHERE o.estado='PENDIENTE') pendientes,
 count(*) FILTER(WHERE o.estado='CONFIRMADO' AND (em.codigo IS DISTINCT FROM 'CONFIRMADO' OR l.estado IS DISTINCT FROM 'PAGADA' OR f.monto IS DISTINCT FROM o.monto OR f.fecha_confirmacion IS NULL OR cf.id_moneda IS DISTINCT FROM o.id_moneda)) inconsistentes
 FROM sgi_asesores_privado.liquidacion_conceptos x JOIN sgi_asesores_privado.liquidaciones l USING(id_liquidacion)
 JOIN sgi_asesores_privado.fin_operaciones o ON o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion
 LEFT JOIN public.fin_movimientos f ON f.id_movimiento=o.id_movimiento LEFT JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
 LEFT JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera)
 WHERE x.tipo='COMISION' AND x.origen=p_comision AND x.activo AND o.estado<>'RECHAZADO'
 ) SELECT jsonb_build_object('confirmado',(directo.d->>'confirmado')::numeric+consolidado.confirmado,'pendientes',(directo.d->>'pendientes')::bigint+consolidado.pendientes,'inconsistentes',(directo.d->>'inconsistentes')::bigint+consolidado.inconsistentes) FROM directo CROSS JOIN consolidado
$function$
;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.preliquidar(p_asesor bigint, p_periodo date, p_excluir bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE fin date; dias_periodo integer; tipo text; items jsonb:='[]'; incidencias jsonb:='[]'; monedas integer[]; bruto numeric; com numeric; bon numeric; des numeric; neto numeric; faltan integer; pendientes integer; omitidos integer; datos jsonb; b sgi_asesores_privado.bonos%ROWTYPE; res jsonb; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 fin:=sgi_asesores_privado.fin_quincena(p_periodo); dias_periodo:=fin-p_periodo+1;
 SELECT t.codigo INTO tipo FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE a.id_asesor=p_asesor;
 IF tipo IS NULL OR tipo NOT IN ('INTERNO','EXTERNO') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor inválido.'; END IF;
 IF tipo='INTERNO' THEN
  WITH fechas AS (SELECT g::date d FROM generate_series(p_periodo::timestamp,fin::timestamp,interval '1 day') g),
  laborales AS (SELECT f.d,c.id_condicion,c.sueldo_mensual,c.id_moneda,t.id_trabajador FROM fechas f
  JOIN public.com_asesores a ON a.id_asesor=p_asesor
  LEFT JOIN LATERAL(SELECT w.id_trabajador FROM public.rrhh_trabajadores w WHERE w.id_persona=a.id_persona AND w.fecha_ingreso<=f.d AND (w.fecha_cese IS NULL OR w.fecha_cese>=f.d) ORDER BY w.fecha_ingreso DESC,w.id_trabajador DESC LIMIT 1)t ON true
  LEFT JOIN LATERAL(SELECT l.* FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=p_asesor AND l.id_trabajador=t.id_trabajador AND l.desde<=f.d ORDER BY l.desde DESC LIMIT 1)c ON true)
  SELECT count(*) FILTER(WHERE id_trabajador IS NOT NULL AND id_condicion IS NULL),
  coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','SUELDO','origen',x.id_condicion,'idMoneda',x.id_moneda,'importe',x.importe,'detalle',to_jsonb(x)) ORDER BY x.id_condicion) FROM (
   SELECT id_condicion,id_moneda,sueldo_mensual,min(d) desde,max(d) hasta,count(*) dias,round(sueldo_mensual*count(*)/(2*dias_periodo),2) importe FROM laborales WHERE id_condicion IS NOT NULL GROUP BY id_condicion,id_moneda,sueldo_mensual)x),'[]')
  INTO faltan,items FROM laborales;
  IF faltan>0 THEN incidencias:=incidencias||jsonb_build_array('FALTAN_CONDICIONES_LABORALES:'||faltan); END IF;
  SELECT count(*) INTO pendientes FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha BETWEEN p_periodo AND fin AND estado='FALTA_PENDIENTE';
  IF pendientes>0 THEN incidencias:=incidencias||jsonb_build_array('FALTAS_POR_EVALUAR:'||pendientes); END IF;
 END IF;
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','COMISION','origen',c.id_comision,'idMoneda',c.id_moneda,'importe',c.monto_comision_final,'detalle',jsonb_build_object('codigo',c.codigo,'venta',va.id_venta,'fechaAprobacion',c.fecha_aprobacion)) ORDER BY c.id_comision)
 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.cfg_estados_comision e USING(id_estado_comision)
 WHERE va.id_asesor=p_asesor AND e.codigo='APROBADA' AND c.snapshot_motor IS NOT NULL AND c.fecha_pago IS NULL AND (c.fecha_aprobacion AT TIME ZONE 'America/Lima')::date<=fin
 AND sgi_asesores_privado.anulacion_bloqueante(va.id_venta) IS NULL AND (sgi_asesores_privado.elegibilidad(va.id_venta)->>'elegible')::boolean
 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'confirmado')::numeric=0 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'pendientes')::int=(SELECT count(*) FROM sgi_asesores_privado.liquidacion_conceptos x JOIN sgi_asesores_privado.fin_operaciones o ON o.tipo='LIQUIDACION' AND o.origen=x.id_liquidacion AND o.estado='PENDIENTE' WHERE x.id_liquidacion=p_excluir AND x.tipo='COMISION' AND x.origen=c.id_comision AND x.activo) AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'inconsistentes')::int=0
 AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='COMISION' AND x.origen=c.id_comision AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 FOR b IN SELECT * FROM sgi_asesores_privado.bonos WHERE id_asesor=p_asesor AND periodo=p_periodo AND anulado_en IS NULL ORDER BY id_bono LOOP
  res:=sgi_asesores_privado.bono_resultado(b);
  IF (res->>'cumple')::boolean THEN items:=items||jsonb_build_array(jsonb_build_object('tipo','BONO','origen',b.id_bono,'idMoneda',b.id_moneda,'importe',b.monto,'detalle',jsonb_build_object('nombre',b.nombre,'tipo',b.tipo,'meta',b.meta)||res)); END IF;
 END LOOP;
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','DESCUENTO','origen',a.id_asistencia,'idMoneda',a.id_moneda,'importe',-a.descuento_propuesto,'detalle',jsonb_build_object('fecha',a.fecha,'version',a.version,'sueldo',a.sueldo_base,'divisor',a.divisor_dias)) ORDER BY a.id_asistencia) FROM sgi_asesores_privado.asistencias a WHERE a.id_asesor=p_asesor AND a.fecha BETWEEN p_periodo AND fin AND a.estado='INJUSTIFICADA' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='DESCUENTO' AND x.origen=a.id_asistencia AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 SELECT array_agg(DISTINCT (x->>'idMoneda')::integer),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='SUELDO'),0),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='COMISION'),0),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='BONO'),0),-coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='DESCUENTO'),0),coalesce(sum((x->>'importe')::numeric),0)
 INTO monedas,bruto,com,bon,des,neto FROM jsonb_array_elements(items)x;
 IF coalesce(cardinality(monedas),0)<>1 THEN incidencias:=incidencias||jsonb_build_array(CASE WHEN monedas IS NULL THEN 'SIN_CONCEPTOS' ELSE 'MONEDAS_DISTINTAS' END); END IF;
 IF neto<0 OR des>bruto THEN incidencias:=incidencias||jsonb_build_array('DESCUENTO_SUPERA_SUELDO'); END IF;
 IF fin>=hoy THEN incidencias:=incidencias||jsonb_build_array('QUINCENA_NO_CERRADA'); END IF;
 datos:=jsonb_build_object('idAsesor',p_asesor,'periodo',p_periodo,'hasta',fin,'idMoneda',CASE WHEN cardinality(monedas)=1 THEN monedas[1] END,'items',items,'sueldo',bruto,'comisiones',com,'bonos',bon,'descuentos',des,'total',neto,'incidencias',incidencias,'criterio','MITAD_MENSUAL_PRORRATEADA_POR_DIAS_CALENDARIO');
 RETURN datos||jsonb_build_object('huella',encode(sha256(convert_to(datos::text,'UTF8')),'hex'),'listo',jsonb_array_length(incidencias)=0);
END $function$
;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(m fin_movimientos)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE aplica boolean; ref text; fecha date;
BEGIN
 SELECT EXISTS(
  SELECT 1 FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
  JOIN public.fin_categorias c ON c.id_categoria=m.id_categoria
  JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
  JOIN public.cfg_estados_movimiento_financiero e ON e.id_estado_movimiento_financiero=m.id_estado_movimiento_financiero
  WHERE p.id_pago=m.id_pago AND mp.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN')
    AND t.codigo='INGRESO' AND e.codigo='CONFIRMADO') INTO aplica;
 IF NOT aplica THEN
  SELECT EXISTS(SELECT 1 FROM public.fin_categorias c JOIN public.cfg_estados_movimiento_financiero e ON e.id_estado_movimiento_financiero=m.id_estado_movimiento_financiero WHERE c.id_categoria=m.id_categoria AND c.codigo='INGRESO_RECUP_COMISION' AND e.codigo='CONFIRMADO') INTO aplica;
 END IF;
 IF NOT aplica THEN
   DELETE FROM sgi_finanzas_privado.fin_referencias_ingreso_v1 WHERE id_movimiento=m.id_movimiento;
   RETURN;
 END IF;
 ref:=sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(m.numero_operacion);
 fecha:=(m.fecha_movimiento AT TIME ZONE 'America/Lima')::date;
 IF ref IS NULL OR fecha IS NULL OR NOT isfinite(fecha) OR m.id_cuenta_financiera IS NULL
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Ingreso bancario confirmado requiere cuenta, fecha y referencia.'; END IF;
 INSERT INTO sgi_finanzas_privado.fin_referencias_ingreso_v1(id_movimiento,id_cuenta,fecha_bancaria,referencia_normalizada)
 VALUES(m.id_movimiento,m.id_cuenta_financiera,fecha,ref)
 ON CONFLICT(id_movimiento) DO UPDATE SET id_cuenta=excluded.id_cuenta,fecha_bancaria=excluded.fecha_bancaria,
 referencia_normalizada=excluded.referencia_normalizada
 WHERE (fin_referencias_ingreso_v1.id_cuenta,fin_referencias_ingreso_v1.fecha_bancaria,fin_referencias_ingreso_v1.referencia_normalizada)
 IS DISTINCT FROM (excluded.id_cuenta,excluded.fecha_bancaria,excluded.referencia_normalizada);
EXCEPTION WHEN unique_violation THEN
 RAISE EXCEPTION 'OPERACION_DUPLICADA|Ya existe un ingreso bancario confirmado con esta cuenta, fecha y referencia.';
END $function$
;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v4(p_actor bigint, p_busqueda text, p_concepto text, p_estado text, p_desde date, p_hasta date, p_proyecto text, p_moneda text, p_pagina integer, p_tamano integer, p_metodo text DEFAULT 'TODOS'::text, p_cuenta bigint DEFAULT NULL::bigint, p_direccion text DEFAULT 'TODOS'::text, p_periodo boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Requiere finance.view.'; END IF;
 IF p_busqueda IS NULL OR length(p_busqueda)>120 OR p_proyecto IS NULL OR length(p_proyecto)>200
 OR p_concepto IS NULL OR length(p_concepto)>100
 OR p_direccion IS NULL OR p_direccion NOT IN ('TODOS','INGRESO','EGRESO')
 OR p_estado IS NULL OR p_estado NOT IN ('TODOS','CONFIRMADO','REGISTRADO','ANULADO','RECHAZADO','SIN_EFECTO','DEVUELTO','DEVUELTO_PARCIAL','RETENIDO','LIQUIDACION_ASOCIADA')
 OR p_moneda IS NULL OR (p_moneda <> 'TODAS' AND p_moneda !~ '^[A-Z]{3}$')
 OR p_periodo IS NULL OR (p_periodo AND (p_moneda='TODAS' OR p_desde IS NULL OR p_hasta IS NULL))
 OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros del historial inválidos.'; END IF;

WITH f AS (
 SELECT CAST(p_busqueda AS text) texto,CAST(p_concepto AS text) concepto,CAST(p_estado AS text) estado,
 CAST(p_desde AS date) desde,CAST(p_hasta AS date) hasta,CAST(p_proyecto AS text) proyecto,
 CAST(p_moneda AS text) moneda,CAST(p_pagina AS integer) pagina,CAST(p_tamano AS integer) tamano
), pagos AS (
 SELECT p.id_pago AS "idPago",p.codigo,p.fecha_operacion AS "fechaOperacion",
 p.fecha_confirmacion AS "fechaConfirmacion",p.monto,ep.codigo AS estado,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION' WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS tipo,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION'
 WHEN pre.modalidad='REDUCIR_CUOTA' THEN 'AMORTIZACION_CUOTA'
 WHEN pre.modalidad='REDUCIR_PLAZO' THEN 'AMORTIZACION_PLAZO'
 WHEN pre.modalidad='LIQUIDACION_TOTAL' THEN 'LIQUIDACION_ANTICIPADA'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_pago=p.id_pago) THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) THEN 'CUOTA'
 WHEN m.tipo_abono IN ('INICIAL','CONTADO') AND (
   EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_pago=p.id_pago AND rv.id_venta=v.id_venta)
   OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_pago=p.id_pago AND d.id_venta=v.id_venta)
 ) THEN m.tipo_abono
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago ta USING(id_tipo_aplicacion_pago)
   WHERE a.id_pago=p.id_pago AND a.activo AND ta.codigo='INICIAL') THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL AND mv.codigo='CONTADO' THEN 'CONTADO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS concepto,
 v.codigo AS venta,r.codigo AS reserva,p.numero_operacion AS referencia,
 vo.codigo AS comprobante,vo.id_voucher AS "idVoucher",ev.codigo AS "estadoVoucher",
 coalesce(ap.aplicado,0)+coalesce(public.fn_sep_grupo_pago_aplicado_v1(p.id_pago),0) AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",
 coalesce(cf.cuentas,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago))) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago) AS "idCuentaReceptora",mon.codigo AS moneda,p.id_plan_pago AS "idPlanPago",
 'PAGO'::text AS origen,v.id_venta AS "idVenta",
 to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioPago",
 to_char(vo.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioVoucher"
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 LEFT JOIN LATERAL (SELECT a.modalidad FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud) WHERE e.id_pago=p.id_pago LIMIT 1) pre ON true
 LEFT JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 LEFT JOIN public.ven_ventas v ON v.id_venta=coalesce(p.id_venta,pp.id_venta)
 LEFT JOIN public.ven_ventas_medios_pago m ON m.id_venta=v.id_venta
 LEFT JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
 LEFT JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(r.id_lote,v.id_lote)
 LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=coalesce(r.id_persona,titular.id_persona)
 LEFT JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
 LEFT JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
 LEFT JOIN LATERAL (SELECT z.codigo,z.id_voucher,z.id_estado_voucher,z.fecha_creacion FROM public.pag_vouchers z
 WHERE z.id_pago=p.id_pago AND z.activo ORDER BY z.numero_version DESC,z.id_voucher DESC LIMIT 1) vo ON true
 LEFT JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=p.id_pago AND a.activo) ap ON true
 LEFT JOIN LATERAL (SELECT string_agg(DISTINCT c.nombre,', ' ORDER BY c.nombre) cuentas
 FROM public.fin_movimientos fm JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=fm.id_cuenta_financiera
 JOIN public.cfg_estados_movimiento_financiero em ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
 WHERE fm.id_pago=p.id_pago AND em.codigo<>'ANULADO') cf ON true
), declarados AS (
 SELECT NULL::bigint AS "idPago", v.codigo, coalesce(rech.fecha,m.fecha_registro) AS "fechaOperacion",
 NULL::timestamptz AS "fechaConfirmacion", saldo.monto, CASE WHEN rech.id_venta IS NOT NULL THEN 'ANULADO' ELSE 'REGISTRADO' END AS estado,
 'VENTA' AS tipo,m.tipo_abono AS concepto,v.codigo AS venta,NULL::varchar AS reserva,
 m.numero_operacion AS referencia,NULL::varchar AS comprobante,NULL::bigint AS "idVoucher",
 NULL::varchar AS "estadoVoucher",0::numeric AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",m.id_cuenta_declarada AS "idCuentaReceptora",
 mon.codigo AS moneda,NULL::bigint AS "idPlanPago",CASE WHEN rech.id_venta IS NOT NULL THEN 'RECHAZO_VENTA' ELSE 'DECLARADO_VENTA' END::text AS origen,v.id_venta AS "idVenta",NULL::text AS "anioPago",NULL::text AS "anioVoucher"
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 LEFT JOIN sgi_finanzas_privado.ventas_rechazos_definitivos_v1 rech ON rech.id_venta=v.id_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 JOIN public.inm_lotes l ON l.id_lote=v.id_lote
 JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
 JOIN public.cfg_monedas mon ON mon.id_moneda=v.id_moneda
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=titular.id_persona
 CROSS JOIN LATERAL (
   SELECT greatest(m.monto_pendiente_revision-coalesce(sum(pg.monto),0),0) AS monto
   FROM pagos pg WHERE pg."idVenta"=v.id_venta AND pg.concepto=m.tipo_abono AND pg.estado<>'ANULADO'
 ) saldo
 WHERE ((m.estado_revision IN ('PENDIENTE','APROBADO') AND ev.codigo<>'ANULADA' AND rech.id_venta IS NULL)
 OR (rech.id_venta IS NOT NULL AND ev.codigo='ANULADA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes vc WHERE vc.id_venta=v.id_venta)
 AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pp WHERE pp.id_venta=v.id_venta OR (v.id_reserva IS NOT NULL AND pp.id_reserva=v.id_reserva) OR pp.id_plan_pago IN (SELECT id_plan_pago FROM public.pag_planes_pago WHERE id_venta=v.id_venta))))

 AND ((m.tipo_abono='INICIAL' AND mv.codigo='FINANCIADA') OR (m.tipo_abono='CONTADO' AND mv.codigo='CONTADO'))
 AND saldo.monto>0
 AND NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_venta=v.id_venta AND rv.id_pago IS NOT NULL)

), origenes AS (
 SELECT pg.*, 'PAGO:'||pg."idPago" AS "claveFila" FROM pagos pg
 UNION ALL
 SELECT d.*, CASE WHEN d.origen='RECHAZO_VENTA' THEN 'RECHAZO_VENTA:' ELSE 'DECLARADO:' END||d."idVenta" AS "claveFila" FROM declarados d
), codificados AS (
 SELECT o.*,CASE o.concepto WHEN 'SEPARACION' THEN 'SEP' WHEN 'INICIAL' THEN 'INI'
 WHEN 'CUOTA' THEN 'CUO' WHEN 'CONTADO' THEN 'CON' WHEN 'AMORTIZACION_CUOTA' THEN 'PRE' WHEN 'AMORTIZACION_PLAZO' THEN 'PRE' WHEN 'LIQUIDACION_ANTICIPADA' THEN 'PRE' ELSE 'OTR' END AS prefijo
 FROM origenes o
), base_cobros AS (
 SELECT c.*,
 CASE WHEN c.prefijo='PRE' THEN c.codigo::text WHEN c."idPago" IS NOT NULL THEN 'PAG-'||c.prefijo||'-'||c."anioPago"||'-'||
 lpad(c."idPago"::text,greatest(6,length(c."idPago"::text)),'0') END AS "codigoVisible",
 CASE WHEN c.prefijo='PRE' THEN c.comprobante::text WHEN c."idVoucher" IS NOT NULL THEN 'VOU-'||c.prefijo||'-'||c."anioVoucher"||'-'||
 lpad(c."idVoucher"::text,greatest(6,length(c."idVoucher"::text)),'0') END AS "comprobanteVisible"
 FROM codificados c
), liquidaciones_cerradas AS (
 SELECT s.id_solicitud,s.id_reserva,s.id_venta,v.id_reserva AS reserva_venta,
   l.recibido,l.devolucion,l.retencion,l.moneda,z.id_movimiento,z.id_evidencia_pago,z.fecha_cierre
 FROM public.crm_solicitudes_anulacion s
 JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
 JOIN public.crm_anulaciones_liquidaciones l USING(id_solicitud)
 LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
 WHERE s.estado='EJECUTADA' AND z.fecha_cierre IS NOT NULL
 AND l.huella NOT LIKE 'OBSERVADA:%'
 AND (l.devolucion=0 OR EXISTS (
   SELECT 1 FROM public.fin_movimientos m JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
   WHERE m.id_movimiento=z.id_movimiento AND em.codigo='CONFIRMADO' AND m.monto=l.devolucion))
), base AS (
 SELECT b.*, 'INGRESO'::text AS direccion,NULL::bigint AS "idMovimiento",
 NULL::bigint AS "idSolicitud",NULL::bigint AS "idEvidencia",
 CASE WHEN b.estado<>'CONFIRMADO' OR li.cantidad=0 THEN NULL
      WHEN li.cantidad<>1 OR li.agrupado THEN 'LIQUIDACION_ASOCIADA'
      WHEN li.devuelto=li.recibido AND li.recibido>0 THEN 'DEVUELTO'
      WHEN li.devuelto>0 THEN 'DEVUELTO_PARCIAL'
      WHEN li.retencion>0 THEN 'RETENIDO' ELSE 'LIQUIDACION_ASOCIADA' END AS "situacionLiquidacion",
 li.items AS liquidaciones
 FROM base_cobros b
 LEFT JOIN public.pag_pagos p ON p.id_pago=b."idPago"
 LEFT JOIN LATERAL (
  SELECT count(*) cantidad,EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 ga WHERE ga.id_pago=p.id_pago) agrupado,
   sum(q.recibido) recibido,sum(q.devolucion) devuelto,sum(q.retencion) retencion,
   coalesce(jsonb_agg(jsonb_build_object('idSolicitud',q.id_solicitud,'recibido',q.recibido,'devolucion',q.devolucion,'retencion',q.retencion,'moneda',q.moneda) ORDER BY q.id_solicitud),'[]'::jsonb) items
  FROM liquidaciones_cerradas q
  WHERE p.id_pago IS NOT NULL AND (
    (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 ga WHERE ga.id_pago=p.id_pago)
     AND (q.id_venta=b."idVenta" OR p.id_reserva=coalesce(q.id_reserva,q.reserva_venta)))
    OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(q.id_reserva,q.reserva_venta))
  )
 ) li ON true
 UNION ALL
 SELECT NULL::bigint,m.codigo,m.fecha_movimiento,m.fecha_confirmacion,m.monto,
 CASE WHEN em.codigo='PENDIENTE' THEN 'REGISTRADO' ELSE em.codigo END,
 CASE WHEN t.codigo='EGRESO' THEN 'EGRESO' ELSE 'OTRO' END::text,c.codigo,coalesce(v.codigo,CASE WHEN op.tipo='LIQUIDACION' THEN 'LIQ-'||op.origen ELSE 'REC-'||op.origen END),r.codigo,m.numero_operacion,ef.nombre::varchar,NULL::bigint,NULL::varchar,0::numeric,
 coalesce(nullif(trim(concat_ws(' ',pa.nombres,pa.apellido_paterno,pa.apellido_materno)),''),nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'')),
 ip.nombre,lote.codigo,NULL::varchar,cf.nombre,NULL::text,cf.id_cuenta_financiera,mon.codigo,NULL::bigint,
 CASE WHEN t.codigo='EGRESO' THEN 'MOVIMIENTO_EGRESO' ELSE 'MOVIMIENTO_INGRESO' END::text,v.id_venta,NULL::text,NULL::text,t.codigo||':'||m.id_movimiento,'EGR'::text,
 m.codigo,ef.nombre::text,t.codigo::text,m.id_movimiento,z.id_solicitud,z.id_evidencia_pago,NULL::text,'[]'::jsonb
 FROM public.fin_movimientos m
 JOIN public.fin_categorias c USING(id_categoria)
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
 JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera)
 JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN sgi_asesores_privado.fin_operaciones op ON op.id_movimiento=m.id_movimiento
 LEFT JOIN sgi_asesores_privado.fin_evidencias ef ON ef.id=op.id_evidencia
 LEFT JOIN public.com_asesores asa ON asa.id_asesor=op.id_asesor
 LEFT JOIN public.core_personas pa ON pa.id_persona=asa.id_persona
 LEFT JOIN public.crm_anulaciones_regularizacion z ON z.id_movimiento=m.id_movimiento
 LEFT JOIN public.crm_solicitudes_anulacion s ON s.id_solicitud=z.id_solicitud
 LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
 LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva)
 LEFT JOIN public.inm_lotes lote ON lote.id_lote=coalesce(v.id_lote,r.id_lote)
 LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=lote.id_proyecto
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=coalesce(titular.id_persona,r.id_persona)
 WHERE t.codigo='EGRESO' OR (c.codigo='INGRESO_RECUP_COMISION' AND op.tipo='RECUPERACION')
), presentacion AS (
 SELECT b.*, CASE WHEN b.origen='RECHAZO_VENTA' THEN 'RECHAZADO' WHEN b.estado='ANULADO' AND b.direccion='INGRESO'
   AND b."idPago" IS NOT NULL AND b."fechaConfirmacion" IS NULL
   AND b."estadoVoucher"='RECHAZADO'
   AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos fm
      JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
      WHERE fm.id_pago=b."idPago" AND em.codigo='CONFIRMADO')
   THEN 'RECHAZADO' WHEN b.estado='ANULADO' THEN 'SIN_EFECTO'
   ELSE b.estado END AS "estadoPresentacion"
 ,CASE WHEN b.origen='RECHAZO_VENTA' THEN (SELECT r.motivo FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r WHERE r.id_venta=b."idVenta") WHEN b."idVoucher" IS NOT NULL THEN (SELECT v.motivo_rechazo FROM public.pag_vouchers v WHERE v.id_voucher=b."idVoucher") END AS "motivoRechazo"
 FROM base b
), filtrado AS (
 SELECT b.*, (ord.fecha AT TIME ZONE 'America/Lima')::date AS "fechaOrdenDia",ord.fecha AS "fechaOrdenHora"
 FROM presentacion b CROSS JOIN f
 CROSS JOIN LATERAL (SELECT CASE WHEN b."estadoPresentacion"='RECHAZADO' THEN coalesce((SELECT v.fecha_validacion FROM public.pag_vouchers v WHERE v.id_voucher=b."idVoucher"),b."fechaOperacion") ELSE coalesce(b."fechaConfirmacion",b."fechaOperacion") END fecha) ord
 CROSS JOIN LATERAL (SELECT (CASE WHEN b."estadoPresentacion"='RECHAZADO' OR (p_periodo AND b.estado='CONFIRMADO') THEN ord.fecha ELSE b."fechaOperacion" END AT TIME ZONE 'America/Lima')::date dia) d
 WHERE (f.moneda='TODAS' OR b.moneda=f.moneda) AND (p_direccion='TODOS' OR b.direccion=p_direccion) AND (p_metodo='TODOS' OR b."codigoMetodo"=p_metodo) AND (p_cuenta IS NULL OR b."idCuentaReceptora"=p_cuenta)
 AND (f.concepto='TODOS' OR b.concepto=f.concepto OR (f.concepto='PREPAGOS' AND b.concepto IN ('AMORTIZACION_CUOTA','AMORTIZACION_PLAZO','LIQUIDACION_ANTICIPADA')) OR (f.concepto='RECHAZOS_VENTA' AND b.origen='RECHAZO_VENTA'))
 AND (f.estado='TODOS' OR b.estado=f.estado OR b."estadoPresentacion"=f.estado OR b."situacionLiquidacion"=f.estado)
 AND (f.desde IS NULL OR d.dia>=f.desde)
 AND (f.hasta IS NULL OR d.dia<=f.hasta)
 AND (f.proyecto='' OR b.proyecto=f.proyecto)
 AND (f.texto='' OR strpos(lower(concat_ws(' ',b.codigo,b.referencia,b.venta,b.reserva,b.comprobante,b.cliente,b.lote,b.proyecto,b."codigoVisible",b."comprobanteVisible",CASE WHEN b."idSolicitud" IS NOT NULL THEN 'ANU-'||lpad(b."idSolicitud"::text,6,'0') END)),lower(f.texto))>0)
), confirmados AS (
 SELECT * FROM filtrado WHERE p_periodo AND estado='CONFIRMADO'
), fuentes AS (
 SELECT CASE WHEN concepto='DEVOLUCION_ANULACION' THEN 'Anulaciones'
 WHEN concepto IN ('COMISION_ASESOR','COMISION_ASESORES','PAGO_COMISION_ASESOR','EGRESO_COMISION_ASESOR') THEN 'Comisiones a asesores'
 WHEN concepto IN ('SUELDO_ASESOR','SUELDO_ASESORES','PAGO_SUELDO_ASESOR','EGRESO_SUELDO_ASESOR') THEN 'Sueldos de asesores'
 ELSE 'Otros egresos' END nombre,monto FROM confirmados WHERE direccion='EGRESO' AND concepto<>'EGRESO_LIQ_ASESOR'
 UNION ALL SELECT x.nombre,x.monto FROM confirmados b JOIN sgi_asesores_privado.fin_operaciones op ON op.id_movimiento=b."idMovimiento" AND op.tipo='LIQUIDACION' JOIN sgi_asesores_privado.liquidaciones l ON l.id_liquidacion=op.origen
 CROSS JOIN LATERAL(VALUES ('Sueldos de asesores',(l.snapshot->>'sueldo')::numeric-(l.snapshot->>'descuentos')::numeric),('Comisiones a asesores',(l.snapshot->>'comisiones')::numeric),('Bonificaciones a asesores',(l.snapshot->>'bonos')::numeric)) x(nombre,monto)
 WHERE b.direccion='EGRESO' AND b.concepto='EGRESO_LIQ_ASESOR'
), pagos_grafico AS (
 SELECT "idPago",max(monto) monto,moneda FROM confirmados WHERE direccion='INGRESO' AND "idPago" IS NOT NULL GROUP BY "idPago",moneda
), cuentas_registradas AS (
 SELECT pg."idPago",cf.nombre::text nombre,m.monto
 FROM pagos_grafico pg JOIN public.fin_movimientos m ON m.id_pago=pg."idPago"
 JOIN public.fin_categorias c ON c.id_categoria=m.id_categoria
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=c.id_tipo_movimiento_financiero
 JOIN public.cfg_estados_movimiento_financiero e ON e.id_estado_movimiento_financiero=m.id_estado_movimiento_financiero
 JOIN public.fin_cuentas_financieras cf ON cf.id_cuenta_financiera=m.id_cuenta_financiera
 JOIN public.cfg_monedas mon ON mon.id_moneda=cf.id_moneda
 WHERE t.codigo='INGRESO' AND e.codigo='CONFIRMADO' AND mon.codigo=pg.moneda
), cuentas_ingreso AS (
 SELECT nombre,monto FROM cuentas_registradas
 UNION ALL SELECT coalesce("cuentaReceptora",'Sin cuenta identificada'),monto FROM confirmados WHERE direccion='INGRESO' AND concepto='INGRESO_RECUP_COMISION'
 UNION ALL SELECT 'Pendiente de conciliación',pg.monto-coalesce(r.monto,0)
 FROM pagos_grafico pg LEFT JOIN (SELECT "idPago",sum(monto) monto FROM cuentas_registradas GROUP BY "idPago") r USING("idPago")
 WHERE pg.monto>coalesce(r.monto,0)
), desglose AS (
 SELECT 'ingresosProyecto' grupo,CASE WHEN concepto='INGRESO_RECUP_COMISION' THEN 'Recuperaciones de asesores' ELSE coalesce(proyecto,'Sin proyecto identificado') END nombre,monto FROM confirmados WHERE direccion='INGRESO'
 UNION ALL SELECT 'ventasProyecto',coalesce(proyecto,'Sin proyecto identificado'),monto FROM confirmados WHERE direccion='INGRESO' AND concepto<>'SEPARACION' AND "idVenta" IS NOT NULL
 UNION ALL SELECT 'separacionesProyecto',coalesce(proyecto,'Sin proyecto identificado'),monto FROM confirmados WHERE direccion='INGRESO' AND concepto='SEPARACION'
 UNION ALL SELECT 'ingresosCuenta',nombre,monto FROM cuentas_ingreso
 UNION ALL SELECT 'egresosFuente',nombre,monto FROM fuentes
 UNION ALL SELECT 'egresosFuente',nombre,0::numeric FROM (VALUES ('Anulaciones'),('Comisiones a asesores'),('Sueldos de asesores'),('Bonificaciones a asesores')) v(nombre)
 UNION ALL SELECT 'egresosCuenta',coalesce("cuentaReceptora",'Sin cuenta identificada'),monto FROM confirmados WHERE direccion='EGRESO'
), resumen AS (
 SELECT count(*) total,coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='INGRESO'),0) confirmado,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='INGRESO'),0) registrado,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='INGRESO'),0) anulado,
 coalesce(sum(monto) FILTER(WHERE "estadoPresentacion"='RECHAZADO' AND direccion='INGRESO'),0) rechazado,
 coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='EGRESO'),0) egresos,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='EGRESO'),0) egresos_pendientes,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='EGRESO'),0) egresos_anulados,
 coalesce(sum("montoAplicado") FILTER(WHERE estado='CONFIRMADO'),0) aplicado,
 coalesce(sum(greatest(monto-"montoAplicado",0)) FILTER(WHERE estado='CONFIRMADO' AND "idPlanPago" IS NOT NULL),0) sin_imputar FROM filtrado
), pagina AS (
 SELECT * FROM filtrado ORDER BY "fechaOrdenDia" DESC NULLS LAST,"fechaOrdenHora" DESC NULLS LAST,"claveFila" DESC
 LIMIT (SELECT tamano FROM f) OFFSET (SELECT (pagina-1)*tamano FROM f)
)
SELECT jsonb_build_object('pagina',f.pagina,'tamano',f.tamano,'total',s.total,
 'paginas',greatest(1,ceil(s.total::numeric/f.tamano)::int),
 'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p."fechaOrdenDia" DESC NULLS LAST,p."fechaOrdenHora" DESC NULLS LAST,p."claveFila" DESC) FROM pagina p),'[]'::jsonb),
 'resumen',CASE WHEN f.moneda='TODAS' THEN NULL ELSE jsonb_build_object('confirmado',s.confirmado,'registrado',s.registrado,'anulado',s.anulado,'rechazado',s.rechazado,
 'aplicado',s.aplicado,'confirmadoSinImputarFinanciamiento',s.sin_imputar,'egresos',s.egresos,'egresosPendientes',s.egresos_pendientes,'egresosAnulados',s.egresos_anulados,'neto',s.confirmado-s.egresos) END,
 'categorias',CASE WHEN f.moneda='TODAS' THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.direccion,q.concepto) FROM (SELECT direccion,concepto,sum(monto) monto FROM filtrado WHERE estado='CONFIRMADO' GROUP BY direccion,concepto) q),'[]'::jsonb) END,
 'graficos',CASE WHEN NOT p_periodo THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.grupo,g.monto DESC,g.nombre) FROM (SELECT grupo,nombre,sum(monto) monto FROM desglose GROUP BY grupo,nombre) g),'[]'::jsonb) END,
 'conceptosEgreso',coalesce((SELECT jsonb_agg(jsonb_build_object('codigo',c.codigo,'nombre',c.nombre) ORDER BY c.nombre) FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE t.codigo='EGRESO'),'[]'::jsonb),
 'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',coalesce((SELECT jsonb_agg(nombre ORDER BY nombre) FROM (SELECT DISTINCT proyecto AS nombre FROM base WHERE proyecto IS NOT NULL) q),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(codigo ORDER BY codigo) FROM public.cfg_monedas WHERE activo),'[]'::jsonb),
 'meses',CASE WHEN NOT p_periodo THEN '[]'::jsonb ELSE coalesce((
 SELECT jsonb_agg(jsonb_build_object('mes',to_char(g.inicio,CASE WHEN p_hasta-p_desde<=62 THEN 'DD/MM/YYYY' WHEN p_hasta-p_desde<=730 THEN 'MM/YYYY' ELSE 'YYYY' END),
 'confirmado',coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='INGRESO'
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')>=g.inicio
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')<g.inicio+paso.intervalo),0),
 'egresos',coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='EGRESO'
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')>=g.inicio
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')<g.inicio+paso.intervalo),0)) ORDER BY g.inicio)
 FROM (SELECT CASE WHEN p_hasta-p_desde<=62 THEN interval '1 day' WHEN p_hasta-p_desde<=730 THEN interval '1 month' ELSE interval '1 year' END intervalo,
 CASE WHEN p_hasta-p_desde<=62 THEN p_desde::timestamp WHEN p_hasta-p_desde<=730 THEN date_trunc('month',p_desde::timestamp) ELSE date_trunc('year',p_desde::timestamp) END inicio) paso
 CROSS JOIN LATERAL generate_series(paso.inicio,p_hasta::timestamp,paso.intervalo) g(inicio)
 ),'[]'::jsonb) END
 ) INTO v_resultado FROM f CROSS JOIN resumen s;
 RETURN v_resultado;
END;
$function$
;
