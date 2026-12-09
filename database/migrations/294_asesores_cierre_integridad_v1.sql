-- Bloque 8: cierre administrativo e integridad histórica.
CREATE OR REPLACE FUNCTION public.sp_asesores_liquidacion_decidir_v1(p_actor bigint, p_id bigint, p_accion text, p_huella text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; datos jsonb; nuevo text;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',l.id_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=l.id_asesor FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 OR p_huella IS DISTINCT FROM l.huella OR p_accion IS NULL OR p_accion NOT IN ('APROBAR','ANULAR') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_accion='APROBAR' THEN
  IF l.estado<>'REVISADA' OR l.revisado_por=p_actor THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Revisión y aprobación requieren responsables distintos.'; END IF;
  datos:=sgi_asesores_privado.preliquidar(l.id_asesor,l.periodo,l.id_liquidacion);
  IF NOT (datos->>'listo')::boolean OR datos->>'huella' IS DISTINCT FROM l.huella THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Conceptos cambiaron. Anule y vuelva a revisar.'; END IF;
  IF l.total=0 THEN
   IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=p_id AND x.activo AND x.tipo IN ('COMISION','BONO') AND x.importe<>0) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=p_id AND o.estado<>'RECHAZADO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Cierre sin pago incompatible con obligaciones o registro financiero.'; END IF;
   nuevo:='LIQUIDADA_SIN_PAGO';
  ELSE nuevo:='APROBADA'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado=nuevo,aprobado_por=p_actor,aprobado_en=now() WHERE id_liquidacion=p_id;
 ELSE
  IF l.estado NOT IN ('REVISADA','APROBADA','OBSERVADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación no anulable.'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado='ANULADA' WHERE id_liquidacion=p_id;
  UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id; nuevo:='ANULADA';
 END IF;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(p_id,nuevo,trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',p_id,'estado',nuevo);
END $function$
;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_comision_anulacion()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE venta bigint; estado text; anterior text;
BEGIN
 SELECT id_venta INTO venta FROM public.com_ventas_asesores WHERE id_venta_asesor=NEW.id_venta_asesor;
 SELECT codigo INTO estado FROM public.cfg_estados_comision WHERE id_estado_comision=NEW.id_estado_comision;
 IF TG_OP='UPDATE' THEN
   SELECT codigo INTO anterior FROM public.cfg_estados_comision WHERE id_estado_comision=OLD.id_estado_comision;
   IF anterior IN ('PAGADA','ANULADA') AND (to_jsonb(NEW)-'fecha_actualizacion') IS DISTINCT FROM (to_jsonb(OLD)-'fecha_actualizacion')
   THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión histórica protegida.'; END IF;
 END IF;
 IF estado='PAGADA' AND NEW.snapshot_motor IS NOT NULL AND (TG_OP='INSERT' OR anterior IS DISTINCT FROM 'PAGADA') THEN
   IF TG_OP='INSERT' OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x JOIN sgi_asesores_privado.liquidaciones l USING(id_liquidacion) JOIN sgi_asesores_privado.fin_operaciones o ON o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion JOIN public.fin_movimientos f ON f.id_movimiento=o.id_movimiento JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE x.tipo='COMISION' AND x.origen=NEW.id_comision AND x.activo AND l.estado='PAGADA' AND o.estado='CONFIRMADO' AND em.codigo='CONFIRMADO' AND x.importe=NEW.monto_comision_final AND f.monto=o.monto AND o.decisor=NEW.id_usuario_pago) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión sin desembolso consolidado confirmado.'; END IF;
 END IF;
 IF (TG_OP='INSERT' OR estado IS DISTINCT FROM anterior) AND estado<>'ANULADA'
     AND sgi_asesores_privado.anulacion_bloqueante(venta) IS NOT NULL THEN
   RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión bloqueada por anulación.';
 END IF;
 RETURN NEW;
END $function$
;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.proteger_comision_historica_borrar() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF OLD.snapshot_motor IS NOT NULL OR EXISTS(SELECT 1 FROM public.cfg_estados_comision e WHERE e.id_estado_comision=OLD.id_estado_comision AND e.codigo IN ('PAGADA','ANULADA')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión histórica no eliminable.'; END IF;
 RETURN OLD;
END $$;
CREATE TRIGGER trg_proteger_comision_historica_borrar BEFORE DELETE ON public.com_comisiones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.proteger_comision_historica_borrar();
-- Once a period has been paid or closed with zero net, its attendance source cannot be silently changed.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_asistencia_cerrada() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint; f date;
BEGIN
 IF TG_OP='DELETE' THEN a:=OLD.id_asesor; f:=OLD.fecha; ELSE a:=NEW.id_asesor; f:=NEW.fecha; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=a FOR UPDATE;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=a AND f BETWEEN l.periodo AND l.hasta AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO')) OR (TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=OLD.id_asesor AND OLD.fecha BETWEEN l.periodo AND l.hasta AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO'))) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Asistencia de periodo cerrado; requiere regularización independiente.'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_asistencia_cerrada BEFORE INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_asistencia_cerrada();
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_condicion_cerrada() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=NEW.id_asesor FOR UPDATE;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=NEW.id_asesor AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO') AND l.hasta>=NEW.desde AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales n WHERE n.id_asesor=NEW.id_asesor AND n.id_trabajador=NEW.id_trabajador AND n.desde>NEW.desde AND n.desde<=l.periodo)) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La condición afecta un periodo cerrado; requiere regularización independiente.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_condicion_cerrada BEFORE INSERT ON sgi_asesores_privado.condiciones_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_condicion_cerrada();
-- Prevent legacy direct disbursements for motor commissions, even before they are reserved.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_liq_egreso() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF NEW.id_comision IS NOT NULL AND (EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos WHERE tipo='COMISION' AND origen=NEW.id_comision AND activo) OR EXISTS(SELECT 1 FROM public.com_comisiones c WHERE c.id_comision=NEW.id_comision AND c.snapshot_motor IS NOT NULL)) THEN
  -- Allow administrative resolution of existing legacy pending movements, not new or changed payments.
  IF TG_OP='UPDATE' AND NEW.id_comision=OLD.id_comision AND EXISTS(SELECT 1 FROM public.cfg_estados_movimiento_financiero e WHERE e.id_estado_movimiento_financiero=NEW.id_estado_movimiento_financiero AND e.codigo='ANULADO') THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión del motor: desembolso únicamente mediante liquidación consolidada.';
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.proteger_comision_historica_borrar(),sgi_asesores_privado.guard_asistencia_cerrada(),sgi_asesores_privado.guard_condicion_cerrada() FROM PUBLIC,anon,authenticated;
