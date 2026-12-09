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
   VALUES(c.id_comision,NEW.id_solicitud,evento,anterior,actor) ON CONFLICT DO NOTHING;
 END LOOP;
 RETURN NEW;
END $$;
