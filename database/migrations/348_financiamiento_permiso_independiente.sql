-- Separación del permiso de consulta financiera: no modificar el alcance comercial general.
BEGIN;
CREATE FUNCTION sgi_avisos_privado.finanzas_cartera(p_actor bigint) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT sgi_avisos_privado.persona_activa(p_actor) IS NOT NULL
 AND sgi_avisos_privado.rol(p_actor,ARRAY['FINANZAS'])
 AND sgi_avisos_privado.permiso(p_actor,'finance.view')
 AND sgi_avisos_privado.permiso(p_actor,'financing.view')
$$;
CREATE FUNCTION sgi_avisos_privado.puede_consultar_venta_financiera(p_actor bigint,p_venta bigint) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT coalesce(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false)
 OR (sgi_avisos_privado.finanzas_cartera(p_actor)
     AND EXISTS(SELECT 1 FROM public.ven_ventas WHERE id_venta=p_venta))
$$;
-- Solo funciones de lectura; no ampliar fn_crm_puede_consultar_venta_v1 ni los RPC de escritura.
DO $patch$
DECLARE firma text; d text; anterior text;
BEGIN
 FOREACH firma IN ARRAY ARRAY[
 'public.sp_crm_saldo_venta_v1(bigint,bigint)',
 'public.sp_crm_cronograma_venta_v3(bigint,bigint)',
 'public.sp_fin_alertas_cuotas_v1(bigint,character varying,integer,integer)',
 'public.sp_fin_cartera_backoffice_v3(bigint,text,text,integer,integer,timestamptz,timestamptz,text,text,text,date,date)'
 ] LOOP
   d:=pg_get_functiondef(firma::regprocedure);
   IF position('public.fn_crm_puede_consultar_venta_v1(' IN d)=0 THEN
     RAISE EXCEPTION 'FINANZAS_348_ANCLA|%',firma;
   END IF;
   d:=replace(d,'public.fn_crm_puede_consultar_venta_v1(','sgi_avisos_privado.puede_consultar_venta_financiera(');
   IF firma LIKE 'public.sp_fin_%' THEN
     anterior:=d;
     d:=regexp_replace(d,
       'NOT[[:space:]]+coalesce\(public\.fn_usuario_tiene_permiso_seguridad\([[:space:]]*p_actor,[[:space:]]*''sales\.view''::varchar\),false\)',
       'NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,''sales.view''::varchar),false) OR sgi_avisos_privado.finanzas_cartera(p_actor))','i');
     IF anterior=d THEN RAISE EXCEPTION 'FINANZAS_348_PERMISO|%',firma; END IF;
   END IF;
   EXECUTE d;
 END LOOP;
END $patch$;
REVOKE ALL ON FUNCTION sgi_avisos_privado.finanzas_cartera(bigint),sgi_avisos_privado.puede_consultar_venta_financiera(bigint,bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
