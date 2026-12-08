-- 261: correos de comprobante de prepago antes de la creación del ingreso.
BEGIN;
ALTER TABLE sgi_finanzas_privado.pag_solicitudes_prepago_v1 ADD COLUMN numero_publico bigint GENERATED ALWAYS AS IDENTITY;
ALTER TABLE sgi_finanzas_privado.pag_solicitudes_prepago_v1 ADD UNIQUE(numero_publico);
CREATE FUNCTION sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(p_numero bigint,p_fecha timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT 'SOL-PRE-'||to_char(p_fecha AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p_numero::text,greatest(6,length(p_numero::text)),'0')
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(bigint,timestamptz) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ALTER COLUMN id_pago DROP NOT NULL;
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ADD COLUMN id_carga_prepago uuid REFERENCES sgi_finanzas_privado.pag_evidencias_prepago_v1(id_carga);
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ADD CONSTRAINT ck_aviso_pago_o_evidencia_v1 CHECK (
 (id_pago IS NOT NULL AND id_carga_prepago IS NULL AND evento IN ('RECIBIDO','CONFIRMADO','RECHAZADO')) OR
 (id_pago IS NULL AND id_carga_prepago IS NOT NULL AND id_venta IS NOT NULL AND id_reserva IS NULL AND evento IN ('RECIBIDO','OBSERVADO','RECHAZADO')));
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 DROP CONSTRAINT avisos_correo_pago_v1_evento_check;
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ADD CONSTRAINT avisos_correo_pago_v1_evento_check CHECK(evento IN ('RECIBIDO','CONFIRMADO','RECHAZADO','OBSERVADO'));
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ADD UNIQUE(id_carga_prepago,evento);
CREATE FUNCTION sgi_finanzas_privado.trg_correo_evidencia_prepago_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF NEW.estado IS NOT DISTINCT FROM OLD.estado OR NEW.estado NOT IN ('RECIBIDA','OBSERVADA','RECHAZADA') OR NEW.recibido_en IS NULL THEN RETURN NEW; END IF;
 INSERT INTO sgi_finanzas_privado.avisos_correo_pago_v1(id_carga_prepago,evento,id_persona,id_venta,referencia,codigo_pago,proyecto,lote,concepto,monto,moneda,fecha_operacion,motivo)
 SELECT NEW.id_carga,CASE NEW.estado WHEN 'RECIBIDA' THEN 'RECIBIDO' WHEN 'OBSERVADA' THEN 'OBSERVADO' ELSE 'RECHAZADO' END,
 u.id_persona,s.id_venta,v.codigo,sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(s.numero_publico,s.creado_en),
 pr.nombre,l.codigo,CASE s.modalidad WHEN 'LIQUIDACION_TOTAL' THEN 'Liquidación anticipada' WHEN 'REDUCIR_PLAZO' THEN 'Amortización · reducir plazo' ELSE 'Amortización · reducir cuota' END,
 NEW.monto_declarado,mon.codigo,NEW.fecha_declarada,CASE WHEN NEW.estado<>'RECIBIDA' THEN NEW.mensaje END
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s JOIN public.seg_usuarios u ON u.id_usuario=s.id_actor
 JOIN public.core_personas pe ON pe.id_persona=u.id_persona AND pe.activo
 JOIN public.ven_ventas v ON v.id_venta=s.id_venta JOIN public.inm_lotes l USING(id_lote)
 JOIN public.inm_proyectos pr USING(id_proyecto) JOIN public.cfg_monedas mon ON mon.id_moneda=s.id_moneda
 WHERE s.id_solicitud=NEW.id_solicitud AND s.id_actor=NEW.id_actor AND s.monto_declarado=NEW.monto_declarado
 AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=s.id_venta AND cl.id_persona=u.id_persona AND cl.activo)
 ON CONFLICT(id_carga_prepago,evento) DO NOTHING;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.trg_correo_evidencia_prepago_v1() FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
CREATE TRIGGER trg_correo_evidencia_prepago_v1 AFTER UPDATE OF estado ON sgi_finanzas_privado.pag_evidencias_prepago_v1
FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_correo_evidencia_prepago_v1();
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a sgi_finanzas_privado.pag_solicitudes_prepago_v1)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT jsonb_build_object('idSolicitud',a.id_solicitud,'codigoSolicitud',sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(a.numero_publico,a.creado_en),'idVenta',a.id_venta,'idPlan',a.id_plan_origen,
 'estado',a.estado,'modalidad',a.modalidad,'fechaCorte',a.fecha_corte,'validaHastaFecha',a.fecha_corte,
 'montoCotizado',a.monto_declarado,'capitalExtraordinario',a.capital_extraordinario,
 'interesDevengado',a.interes_devengado,'simulacion',a.simulacion,'conformidadEn',a.conformidad_en,
 'vigenteHoy',a.fecha_corte=(now() AT TIME ZONE 'America/Lima')::date,
 'pagoHabilitado',false,'advertencia','Conformidad sobre una cotizacion; no es autorizacion de deposito ni confirmacion de pago.')
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v2(p_destinatario text)
 RETURNS TABLE(id_aviso bigint, intento integer, evento text, destinatario text, nombre text, referencia text, codigo_pago text, proyecto text, lote text, concepto text, monto numeric, moneda text, fecha_operacion date, fecha_evento timestamp with time zone, motivo text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF p_destinatario IS NOT NULL AND (length(btrim(p_destinatario)) NOT BETWEEN 3 AND 254 OR position('@' in p_destinatario)=0) THEN RAISE EXCEPTION 'DESTINATARIO_DE_PRUEBA_INVALIDO'; END IF;
 UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET estado='AGOTADO',finalizado_en=now(),ultimo_error='LIMITE_INTENTOS' WHERE a.estado='PENDIENTE' AND a.intentos>=6 AND a.intentar_en<=now() AND (p_destinatario IS NULL OR EXISTS(
 SELECT 1 FROM public.core_personas pe JOIN public.core_personas_contactos c USING(id_persona) JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
 WHERE pe.id_persona=a.id_persona AND pe.activo AND t.codigo='EMAIL' AND t.activo AND c.activo AND c.principal AND c.verificado AND lower(btrim(c.valor))=lower(btrim(p_destinatario))));
 RETURN QUERY WITH candidato AS (
  SELECT a.id_aviso FROM sgi_finanzas_privado.avisos_correo_pago_v1 a
  WHERE a.estado='PENDIENTE' AND a.intentos<6 AND a.intentar_en<=now() AND (p_destinatario IS NULL OR EXISTS(
 SELECT 1 FROM public.core_personas pe JOIN public.core_personas_contactos c USING(id_persona) JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
 WHERE pe.id_persona=a.id_persona AND pe.activo AND t.codigo='EMAIL' AND t.activo AND c.activo AND c.principal AND c.verificado AND lower(btrim(c.valor))=lower(btrim(p_destinatario))))
  -- Conserva el orden recibido antes de confirmado si ambos están listos.
  ORDER BY a.id_aviso LIMIT 1 FOR UPDATE SKIP LOCKED
 ), reservado AS (
  UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET intentos=a.intentos+1,intentar_en=now()+interval '15 minutes'
  FROM candidato c WHERE a.id_aviso=c.id_aviso RETURNING a.*
 )
 SELECT a.id_aviso,a.intentos,a.evento,contacto.valor::text,concat_ws(' ',pe.nombres,pe.apellido_paterno)::text,
 a.referencia,a.codigo_pago,a.proyecto,a.lote,a.concepto,a.monto,a.moneda,a.fecha_operacion,a.fecha_evento,a.motivo
 FROM reservado a LEFT JOIN public.core_personas pe ON pe.id_persona=a.id_persona AND pe.activo
 LEFT JOIN LATERAL (
  SELECT c.valor FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
  WHERE pe.id_persona IS NOT NULL AND c.id_persona=a.id_persona AND t.codigo='EMAIL' AND t.activo AND c.principal AND c.verificado AND c.activo AND (p_destinatario IS NULL OR lower(btrim(c.valor))=lower(btrim(p_destinatario)))
  AND ((a.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.ven_reservas re WHERE re.id_reserva=a.id_reserva AND re.id_persona=a.id_persona))
    OR (a.id_reserva IS NULL AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)))
  AND ((EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_pago=a.id_pago
   AND p.monto=a.monto AND (a.evento='RECIBIDO' OR (a.evento='CONFIRMADO' AND ep.codigo='CONFIRMADO') OR (a.evento='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)))) OR EXISTS(
   SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 e
   JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 s USING(id_solicitud)
   JOIN public.seg_usuarios u ON u.id_usuario=e.id_actor AND u.id_persona=a.id_persona
   WHERE e.id_carga=a.id_carga_prepago AND s.id_venta=a.id_venta AND e.id_actor=s.id_actor
    AND e.monto_declarado=a.monto AND e.recibido_en IS NOT NULL
    AND (a.evento='RECIBIDO' OR (
      ((a.evento='OBSERVADO' AND e.estado='OBSERVADA' AND s.estado='OBSERVADA')
       OR (a.evento='RECHAZADO' AND e.estado='RECHAZADA' AND s.estado='RECHAZADA'))
      AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=s.id_solicitud AND z.numero_version>e.numero_version AND z.recibido_en IS NOT NULL)
    ))
  ))
  ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END $function$;
COMMIT;
