-- Bloque 3. No crea ingresos, egresos ni descuentos de sueldo.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR'));
CREATE TABLE sgi_asesores_privado.anulaciones_eventos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_comision bigint NOT NULL REFERENCES public.com_comisiones(id_comision),
 id_solicitud bigint NOT NULL REFERENCES public.crm_solicitudes_anulacion(id_solicitud),
 evento text NOT NULL CHECK(evento IN ('BLOQUEO','RECHAZADA','CANCELADA','ANULACION_ECONOMICA','REVISION_DESEMBOLSO','RECUPERACION_POR_EVALUAR')),
 estado_previo text NOT NULL,
 actor bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_comision,id_solicitud,evento)
);
CREATE TABLE sgi_asesores_privado.recuperaciones (
 id_recuperacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_comision bigint NOT NULL UNIQUE REFERENCES public.com_comisiones(id_comision),
 id_solicitud bigint NOT NULL REFERENCES public.crm_solicitudes_anulacion(id_solicitud),
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 monto_comision numeric(14,2) NOT NULL CHECK(monto_comision>=0),
 estado text NOT NULL CHECK(estado IN ('PENDIENTE_EVALUACION','REQUIERE_CONCILIACION','SIN_RECUPERACION','RECUPERACION_AUTORIZADA')),
 monto_pagado numeric(14,2) NOT NULL CHECK(monto_pagado>=0),
 monto_autorizado numeric(14,2),
 decision text CHECK(decision IN ('NO_RECUPERAR','PARCIAL','TOTAL')),
 motivo text,
 actor_decision bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha_decision timestamptz,
 creado_en timestamptz NOT NULL DEFAULT now(),
 CHECK((estado IN ('PENDIENTE_EVALUACION','REQUIERE_CONCILIACION') AND decision IS NULL AND monto_autorizado IS NULL AND actor_decision IS NULL AND fecha_decision IS NULL AND motivo IS NULL)
 OR (estado='SIN_RECUPERACION' AND decision='NO_RECUPERAR' AND monto_autorizado=0 AND actor_decision IS NOT NULL AND fecha_decision IS NOT NULL AND motivo IS NOT NULL)
 OR (estado='RECUPERACION_AUTORIZADA' AND decision IN ('PARCIAL','TOTAL') AND monto_autorizado>0 AND monto_autorizado<=monto_pagado AND actor_decision IS NOT NULL AND fecha_decision IS NOT NULL AND motivo IS NOT NULL)),
 CHECK(decision IS DISTINCT FROM 'TOTAL' OR monto_autorizado=monto_pagado),
 CHECK(decision IS DISTINCT FROM 'PARCIAL' OR monto_autorizado<monto_pagado)
);
ALTER TABLE sgi_asesores_privado.anulaciones_eventos ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.recuperaciones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.anulaciones_eventos,sgi_asesores_privado.recuperaciones FROM PUBLIC,anon,authenticated;

-- El estado de bloqueo es derivado, nunca reemplaza el devengo histórico.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.anulacion_bloqueante(p_venta bigint) RETURNS bigint
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public','pg_temp' AS $$
 SELECT id_solicitud FROM public.crm_solicitudes_anulacion WHERE id_venta=p_venta AND estado NOT IN ('RECHAZADA','CANCELADA') ORDER BY (estado='EJECUTADA') DESC,id_solicitud DESC LIMIT 1
$$;
-- Fuente de pago individual actual. En bloque 6 se ampliará a aplicaciones consolidadas.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.desembolso_comision(p_comision bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public','pg_temp' AS $$
 SELECT jsonb_build_object('confirmado',coalesce(sum(f.monto) FILTER(WHERE e.codigo='CONFIRMADO' AND t.codigo='EGRESO' AND f.fecha_confirmacion IS NOT NULL AND f.id_usuario_confirmacion IS NOT NULL AND cf.id_moneda=c.id_moneda),0),
 'pendientes',count(*) FILTER(WHERE e.codigo='PENDIENTE'),
 'inconsistentes',count(*) FILTER(WHERE e.codigo='CONFIRMADO' AND (t.codigo IS DISTINCT FROM 'EGRESO' OR f.fecha_confirmacion IS NULL OR f.id_usuario_confirmacion IS NULL OR cf.id_moneda IS DISTINCT FROM c.id_moneda)))
 FROM public.com_comisiones c LEFT JOIN public.fin_movimientos f USING(id_comision)
 LEFT JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero)
 LEFT JOIN public.fin_categorias cat USING(id_categoria) LEFT JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 LEFT JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera)
 WHERE c.id_comision=p_comision
$$;

CREATE OR REPLACE FUNCTION sgi_asesores_privado.evento_anulacion_comisiones() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c record; evento text; actor bigint; pago jsonb; confirmado numeric; caso text; anterior text;
BEGIN
 IF NEW.tipo_operacion<>'VENTA' OR NEW.id_venta IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.estado=NEW.estado THEN RETURN NEW; END IF;
 IF TG_OP='INSERT' THEN
   -- La solicitud normal ya bloquea la venta; también protege las altas por otros canales.
   PERFORM 1 FROM public.ven_ventas WHERE id_venta=NEW.id_venta FOR UPDATE;
 END IF;
 IF NEW.estado IN ('RECHAZADA','CANCELADA') THEN
   evento:=NEW.estado; actor:=NEW.id_usuario_decision;
 ELSIF NEW.estado='EJECUTADA' THEN
   IF NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_venta=NEW.id_venta AND e.codigo='ANULADA') THEN
     RAISE EXCEPTION 'ASESOR_CONFLICTO|La venta aún no está anulada.';
   END IF;
   actor:=NEW.id_usuario_ejecucion;
 ELSE
   IF TG_OP='UPDATE' AND OLD.estado NOT IN ('RECHAZADA','CANCELADA') THEN RETURN NEW; END IF;
   evento:='BLOQUEO'; actor:=NEW.id_usuario_solicitante;
 END IF;
 FOR c IN SELECT co.*,ec.codigo estado_comision FROM public.com_comisiones co
 JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.cfg_estados_comision ec USING(id_estado_comision)
 WHERE va.id_venta=NEW.id_venta ORDER BY co.id_comision
 LOOP
   anterior:=c.estado_comision;
   IF NEW.estado='EJECUTADA' THEN
     PERFORM 1 FROM public.com_comisiones WHERE id_comision=c.id_comision FOR UPDATE;
     IF anterior='ANULADA' THEN CONTINUE; END IF;
     pago:=sgi_asesores_privado.desembolso_comision(c.id_comision);
     confirmado:=(pago->>'confirmado')::numeric;
     IF anterior IN ('PENDIENTE','APROBADA') AND c.fecha_pago IS NULL AND confirmado=0 AND (pago->>'pendientes')::int=0 AND (pago->>'inconsistentes')::int=0 THEN
       IF actor IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La ejecución de venta requiere responsable.'; END IF;
       UPDATE public.com_comisiones SET id_estado_comision=(SELECT id_estado_comision FROM public.cfg_estados_comision WHERE codigo='ANULADA' AND activo),
       fecha_anulacion=now(),id_usuario_anulacion=actor,motivo_anulacion=left('Anulación ejecutada #'||NEW.id_solicitud||' · '||NEW.motivo,255),fecha_actualizacion=now()
       WHERE id_comision=c.id_comision;
       evento:='ANULACION_ECONOMICA';
     ELSE
       caso:=CASE WHEN anterior='PAGADA' AND c.fecha_pago IS NOT NULL AND confirmado=c.monto_comision_final AND confirmado>0 AND (pago->>'pendientes')::int=0 AND (pago->>'inconsistentes')::int=0 THEN 'PENDIENTE_EVALUACION' ELSE 'REQUIERE_CONCILIACION' END;
       INSERT INTO sgi_asesores_privado.recuperaciones(id_comision,id_solicitud,id_moneda,monto_comision,estado,monto_pagado)
       VALUES(c.id_comision,NEW.id_solicitud,c.id_moneda,c.monto_comision_final,caso,confirmado) ON CONFLICT(id_comision) DO NOTHING;
       evento:=CASE WHEN caso='PENDIENTE_EVALUACION' THEN 'RECUPERACION_POR_EVALUAR' ELSE 'REVISION_DESEMBOLSO' END;
     END IF;
   ELSIF anterior='ANULADA' THEN CONTINUE;
   END IF;
   INSERT INTO sgi_asesores_privado.anulaciones_eventos(id_comision,id_solicitud,evento,estado_previo,actor)
   VALUES(c.id_comision,NEW.id_solicitud,evento,anterior,actor) ON CONFLICT(id_comision,id_solicitud,evento) DO NOTHING;
 END LOOP;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_asesores_anulacion AFTER INSERT OR UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_anulacion_comisiones();

-- Defensa adicional: ni una aprobación ni un pago pueden atravesar el bloqueo.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_comision_anulacion() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE venta bigint; estado text; anterior text;
BEGIN
 SELECT id_venta INTO venta FROM public.com_ventas_asesores WHERE id_venta_asesor=NEW.id_venta_asesor;
 SELECT codigo INTO estado FROM public.cfg_estados_comision WHERE id_estado_comision=NEW.id_estado_comision;
 IF TG_OP='UPDATE' THEN
   SELECT codigo INTO anterior FROM public.cfg_estados_comision WHERE id_estado_comision=OLD.id_estado_comision;
   IF anterior IN ('PAGADA','ANULADA') AND sgi_asesores_privado.anulacion_bloqueante(venta) IS NOT NULL
       AND (NEW.id_estado_comision,NEW.monto_comision_final,NEW.fecha_pago,NEW.id_usuario_pago,NEW.id_venta_asesor) IS DISTINCT FROM (OLD.id_estado_comision,OLD.monto_comision_final,OLD.fecha_pago,OLD.id_usuario_pago,OLD.id_venta_asesor)
   THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión histórica protegida.'; END IF;
 END IF;
 IF (TG_OP='INSERT' OR estado IS DISTINCT FROM anterior) AND estado<>'ANULADA'
     AND sgi_asesores_privado.anulacion_bloqueante(venta) IS NOT NULL THEN
   RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión bloqueada por anulación.';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_asesores_guard_comision_anulacion BEFORE INSERT OR UPDATE ON public.com_comisiones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_comision_anulacion();

CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_egreso_comision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE com bigint; venta bigint; estado text; mov_estado text;
BEGIN
 IF TG_OP<>'INSERT' AND OLD.id_comision IS NOT NULL THEN
   SELECT codigo INTO mov_estado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=OLD.id_estado_movimiento_financiero;
   IF mov_estado='CONFIRMADO' AND (TG_OP='DELETE' OR (NEW.id_comision,NEW.id_estado_movimiento_financiero,NEW.monto,NEW.id_cuenta_financiera,NEW.id_categoria,NEW.fecha_movimiento,NEW.fecha_confirmacion,NEW.id_usuario_confirmacion,NEW.numero_operacion) IS DISTINCT FROM (OLD.id_comision,OLD.id_estado_movimiento_financiero,OLD.monto,OLD.id_cuenta_financiera,OLD.id_categoria,OLD.fecha_movimiento,OLD.fecha_confirmacion,OLD.id_usuario_confirmacion,OLD.numero_operacion)) THEN
     RAISE EXCEPTION 'ASESOR_CONFLICTO|El egreso confirmado es histórico; use una regularización independiente.';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF NEW.id_comision IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND (NEW.id_comision,NEW.id_estado_movimiento_financiero,NEW.monto,NEW.id_cuenta_financiera,NEW.id_categoria) IS NOT DISTINCT FROM (OLD.id_comision,OLD.id_estado_movimiento_financiero,OLD.monto,OLD.id_cuenta_financiera,OLD.id_categoria) THEN RETURN NEW; END IF;
 com:=NEW.id_comision;
 SELECT va.id_venta INTO venta FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE c.id_comision=com;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=venta FOR UPDATE;
 SELECT e.codigo INTO estado FROM public.com_comisiones c JOIN public.cfg_estados_comision e USING(id_estado_comision) WHERE c.id_comision=com;
 SELECT codigo INTO mov_estado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=NEW.id_estado_movimiento_financiero;
 IF mov_estado IN ('PENDIENTE','CONFIRMADO') AND (estado IS DISTINCT FROM 'APROBADA' OR sgi_asesores_privado.anulacion_bloqueante(venta) IS NOT NULL) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión no disponible para desembolso.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_asesores_guard_egreso BEFORE INSERT OR UPDATE OR DELETE ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_egreso_comision();

-- Reintento al liberar una solicitud: sólo ventas nuevas dentro del corte, sin duplicar.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.reevaluar_anulacion_liberada() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF NEW.id_venta IS NOT NULL AND NEW.estado IN ('RECHAZADA','CANCELADA') AND OLD.estado IS DISTINCT FROM NEW.estado
 AND sgi_asesores_privado.anulacion_bloqueante(NEW.id_venta) IS NULL THEN
  BEGIN
   PERFORM sgi_asesores_privado.generar(NEW.id_venta,false);
  EXCEPTION WHEN OTHERS THEN
   INSERT INTO sgi_asesores_privado.evaluaciones_venta(id_venta,estado,detalle,origen)
   SELECT NEW.id_venta,'INCIDENCIA',jsonb_build_object('motivo','ERROR_REEVALUACION_ANULACION','sqlstate',SQLSTATE),'AUTOMATICO'
   WHERE EXISTS(SELECT 1 FROM public.ven_ventas v JOIN sgi_asesores_privado.motor m ON m.unico WHERE v.id_venta=NEW.id_venta AND m.habilitado AND v.fecha_creacion>=m.corte)
   ON CONFLICT(id_venta) DO UPDATE SET estado='INCIDENCIA',detalle=excluded.detalle,evaluada_en=now()
   WHERE sgi_asesores_privado.evaluaciones_venta.estado NOT IN ('GENERADA','SIN_COMISION');
  END;
 END IF;
 RETURN NEW;
END $$;
CREATE CONSTRAINT TRIGGER trg_asesores_reevaluar_anulacion AFTER UPDATE ON public.crm_solicitudes_anulacion DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.reevaluar_anulacion_liberada();

CREATE OR REPLACE FUNCTION public.sp_asesores_recuperaciones_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."idRecuperacion" DESC) FROM (
 SELECT r.id_recuperacion "idRecuperacion",r.id_comision "idComision",r.id_solicitud "idSolicitud",c.codigo "codigoComision",v.codigo "codigoVenta",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,
 trim(m.codigo) moneda,r.monto_comision "montoComision",r.monto_pagado "montoPagado",r.estado,r.decision,r.monto_autorizado "montoAutorizado",r.motivo,sgi_asesores_privado.nombre_actor(r.actor_decision) responsable,r.fecha_decision "fechaDecision",r.creado_en "creadoEn"
 FROM sgi_asesores_privado.recuperaciones r JOIN public.com_comisiones c USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.ven_ventas v USING(id_venta)
 JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=r.id_moneda
 ) x),'[]'::jsonb);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_recuperacion_decidir_v1(p_actor bigint,p_recuperacion bigint,p_decision text,p_monto numeric,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE r sgi_asesores_privado.recuperaciones%ROWTYPE; venta bigint; asesor bigint; pago jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT va.id_venta,va.id_asesor INTO venta,asesor FROM sgi_asesores_privado.recuperaciones x JOIN public.com_comisiones c USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE x.id_recuperacion=p_recuperacion;
 IF venta IS NULL THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Caso inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',asesor);
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=venta FOR UPDATE;
 SELECT * INTO r FROM sgi_asesores_privado.recuperaciones WHERE id_recuperacion=p_recuperacion FOR UPDATE;
 IF r.estado<>'PENDIENTE_EVALUACION' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Caso decidido o pendiente de conciliación.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion WHERE id_solicitud=r.id_solicitud AND id_venta=venta AND estado='EJECUTADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Anulación no ejecutada.'; END IF;
 pago:=sgi_asesores_privado.desembolso_comision(r.id_comision);
 IF (pago->>'confirmado')::numeric<>r.monto_pagado OR (pago->>'pendientes')::int<>0 OR (pago->>'inconsistentes')::int<>0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Desembolso cambió; requiere conciliación.'; END IF;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 OR p_decision IS NULL OR p_decision NOT IN ('NO_RECUPERAR','PARCIAL','TOTAL') OR p_monto IS NULL OR scale(p_monto)>2
 OR (p_decision='NO_RECUPERAR' AND p_monto<>0) OR (p_decision='PARCIAL' AND (p_monto<=0 OR p_monto>=r.monto_pagado)) OR (p_decision='TOTAL' AND p_monto<>r.monto_pagado)
 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión, importe o sustento inválido.'; END IF;
 UPDATE sgi_asesores_privado.recuperaciones SET estado=CASE WHEN p_decision='NO_RECUPERAR' THEN 'SIN_RECUPERACION' ELSE 'RECUPERACION_AUTORIZADA' END,decision=p_decision,monto_autorizado=p_monto,motivo=trim(p_motivo),actor_decision=p_actor,fecha_decision=now()
 WHERE id_recuperacion=p_recuperacion RETURNING * INTO r;
 RETURN jsonb_build_object('idRecuperacion',r.id_recuperacion,'estado',r.estado,'montoAutorizado',r.monto_autorizado,'mensaje','Decisión registrada. No implica cobro, descuento ni ingreso confirmado.');
END $$;

CREATE OR REPLACE FUNCTION public.sp_asesores_comisiones_listar_v3(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 RETURN coalesce((SELECT jsonb_agg(x.item||jsonb_build_object(
 'bloqueada',s.id_solicitud IS NOT NULL AND x.item->>'estado_comision' IN ('Pendiente','Aprobada'),
 'id_solicitud_anulacion',s.id_solicitud,'estado_anulacion',s.estado,
 'estado_recuperacion',r.estado,'id_recuperacion',r.id_recuperacion,
 'motivo_anulacion',c.motivo_anulacion,'anulado_por',sgi_asesores_privado.nombre_actor(c.id_usuario_anulacion))
 ORDER BY c.id_comision DESC)
 FROM jsonb_array_elements(public.sp_asesores_comisiones_listar_v2(p_actor)) x(item)
 JOIN public.com_comisiones c ON c.id_comision=(x.item->>'id_comision')::bigint JOIN public.com_ventas_asesores va USING(id_venta_asesor)
 LEFT JOIN public.crm_solicitudes_anulacion s ON s.id_solicitud=sgi_asesores_privado.anulacion_bloqueante(va.id_venta)
 LEFT JOIN sgi_asesores_privado.recuperaciones r USING(id_comision)),'[]'::jsonb);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_anulacion_historial_v1(p_actor bigint,p_comision bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'idSolicitud',e.id_solicitud,'evento',e.evento,'estadoPrevio',e.estado_previo,'responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.id) FROM sgi_asesores_privado.anulaciones_eventos e WHERE e.id_comision=p_comision),'[]'::jsonb);
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_asesores_recuperaciones_listar_v1(bigint),public.sp_asesores_recuperacion_decidir_v1(bigint,bigint,text,numeric,text),public.sp_asesores_comisiones_listar_v3(bigint),public.sp_asesores_anulacion_historial_v1(bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_recuperaciones_listar_v1(bigint),public.sp_asesores_recuperacion_decidir_v1(bigint,bigint,text,numeric,text),public.sp_asesores_comisiones_listar_v3(bigint),public.sp_asesores_anulacion_historial_v1(bigint,bigint) TO sigi_app_user,sgi_backend_user,service_role;
