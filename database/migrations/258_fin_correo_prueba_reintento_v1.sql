-- 258: prueba de correo limitada a un destinatario verificado y recuperación explícita de un aviso omitido.
BEGIN;
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ADD COLUMN recuperado_en timestamptz;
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
  AND EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_pago=a.id_pago
   AND p.monto=a.monto AND (a.evento='RECIBIDO' OR (a.evento='CONFIRMADO' AND ep.codigo='CONFIRMADO') OR (a.evento='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)))
  ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END $function$;
CREATE FUNCTION sgi_finanzas_privado.sp_reintentar_correo_pago_omitido_v1(p_codigo text,p_destinatario text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n integer;
BEGIN
 IF p_codigo IS NULL OR p_codigo !~ '^PAG-[A-Z]{3}-[0-9]{4}-[0-9]{6,}$' OR p_destinatario IS NULL OR length(btrim(p_destinatario)) NOT BETWEEN 3 AND 254 OR position('@' in p_destinatario)=0 THEN RAISE EXCEPTION 'DATOS_REINTENTO_INVALIDOS'; END IF;
 UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET estado='PENDIENTE',intentos=0,intentar_en=now(),finalizado_en=NULL,ultimo_error=NULL,recuperado_en=now(),codigo_pago=p.codigo
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 WHERE p.id_pago=a.id_pago AND p.codigo=p_codigo AND p.monto=a.monto
 AND a.estado='OMITIDO' AND a.evento='RECIBIDO' AND a.recuperado_en IS NULL
 AND a.ultimo_error='SIN_CORREO_AUTORIZADO_O_PAGO_NO_VIGENTE' AND ep.codigo IN ('REGISTRADO','CONFIRMADO')
 AND EXISTS(SELECT 1 FROM public.core_personas pe JOIN public.core_personas_contactos c USING(id_persona) JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
 WHERE pe.id_persona=a.id_persona AND pe.activo AND c.activo AND c.principal AND c.verificado AND t.codigo='EMAIL' AND t.activo AND lower(btrim(c.valor))=lower(btrim(p_destinatario)))
 AND ((a.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.ven_reservas re WHERE re.id_reserva=a.id_reserva AND re.id_persona=a.id_persona))
 OR (a.id_reserva IS NULL AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)));
 GET DIAGNOSTICS n=ROW_COUNT;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v2(text),sgi_finanzas_privado.sp_reintentar_correo_pago_omitido_v1(text,text) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v2(text),sgi_finanzas_privado.sp_reintentar_correo_pago_omitido_v1(text,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
