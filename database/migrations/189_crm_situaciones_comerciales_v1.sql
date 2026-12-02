-- 189: situación de operaciones independiente de la etapa CRM.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere crm.view.'; END IF;
 RETURN (WITH visibles AS (
 SELECT p.id_prospecto,p.id_persona FROM public.crm_prospectos p
 WHERE public.fn_crm_puede_consultar_prospecto(p_actor,p.id_prospecto)
 ), operaciones AS (
 SELECT p.id_prospecto AS "idProspecto",cl.id_cliente AS "idCliente",
 (SELECT count(*) FROM public.ven_reservas r JOIN public.cfg_estados_reserva er USING(id_estado_reserva)
 WHERE r.id_persona=p.id_persona AND er.codigo='VIGENTE' AND r.fecha_vencimiento>now()
 AND NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) WHERE v.id_reserva=r.id_reserva AND ev.codigo<>'ANULADA')) AS "separacionesVigentes",
 (SELECT count(*) FROM public.ven_reservas r JOIN public.cfg_estados_reserva er USING(id_estado_reserva)
 WHERE r.id_persona=p.id_persona AND er.codigo='PENDIENTE' AND r.fecha_vencimiento>now()
 AND NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) WHERE v.id_reserva=r.id_reserva AND ev.codigo<>'ANULADA')) AS "separacionesPendientes",
 (SELECT count(DISTINCT v.id_venta) FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.ven_ventas_clientes vc USING(id_venta)
 WHERE vc.id_cliente=cl.id_cliente AND ev.codigo='PENDIENTE' AND NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v.id_venta)) AS "ventasFinanzas",
 (SELECT count(DISTINCT v.id_venta) FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.ven_ventas_clientes vc USING(id_venta)
 WHERE vc.id_cliente=cl.id_cliente AND ev.codigo='PENDIENTE' AND sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v.id_venta)) AS "ventasContrato"
 FROM visibles p LEFT JOIN public.crm_clientes cl ON cl.id_persona=p.id_persona AND cl.activo
 ) SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o."idProspecto"),'[]'::jsonb) FROM operaciones o);
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- Misma validación de Yape/Plin en servidor y navegador.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(p_actor bigint, p_tipo character varying, p_nombre character varying, p_entidad character varying, p_titular character varying, p_numero character varying, p_moneda character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_nombre text:=btrim(coalesce(p_nombre,''));v_entidad text:=btrim(coalesce(p_entidad,''));
 v_titular text:=btrim(coalesce(p_titular,''));v_numero text:=regexp_replace(coalesce(p_numero,''),'[[:space:]-]','','g');
 v_tipo integer;v_moneda integer;v_id bigint;v_codigo varchar(40);v_ultimos char(4);
BEGIN
 IF NOT coalesce(public.fn_fin_gerencia_configura_cuentas_v1(p_actor),false)
 THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia autorizada configura cuentas.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN('CAJA','BILLETERA_DIGITAL') OR p_moneda IS NULL OR p_moneda NOT IN('PEN','USD')
 OR length(v_nombre) NOT BETWEEN 5 AND 120 OR length(v_entidad) NOT BETWEEN 3 AND 120 OR length(v_titular) NOT BETWEEN 5 AND 180
 OR v_nombre ~* '(demo|prueba|test)' OR v_entidad ~* '(demo|prueba|test)' OR v_titular ~* '(demo|prueba|test)'
 OR (p_tipo='CAJA' AND v_numero<>'')
 OR (p_tipo='BILLETERA_DIGITAL' AND (p_moneda<>'PEN' OR lower(v_entidad)<>'yape / plin' OR v_numero !~ '^9[0-9]{8}
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Identificación, tipo, moneda o número inválidos; no se aceptan datos ficticios.'; END IF;
 SELECT id_tipo_cuenta_financiera INTO STRICT v_tipo FROM public.cfg_tipos_cuenta_financiera WHERE codigo=p_tipo AND activo;
 SELECT id_moneda INTO STRICT v_moneda FROM public.cfg_monedas WHERE codigo=p_moneda AND activo;
 -- Serializar duplicados de caja por ubicación/nombre/moneda y de billetera por número real.
 PERFORM pg_advisory_xact_lock(hashtextextended(CASE WHEN p_tipo='CAJA' THEN 'FIN_CAJA:'||lower(v_nombre)||':'||lower(v_entidad)||':'||p_moneda ELSE 'FIN_CUENTA_RECEP:'||v_numero END,0));
 IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE
  (p_tipo='CAJA' AND c.id_tipo_cuenta_financiera=v_tipo AND c.id_moneda=v_moneda AND lower(c.nombre)=lower(v_nombre) AND lower(coalesce(c.entidad_financiera,''))=lower(v_entidad))
  OR (p_tipo='BILLETERA_DIGITAL' AND regexp_replace(coalesce(c.numero_cuenta,''),'[[:space:]-]','','g')=v_numero))
 THEN RAISE EXCEPTION 'CUENTA_EXISTENTE|La cuenta receptora ya está registrada.'; END IF;
 v_codigo:='FIN-REC-'||upper(left(replace(gen_random_uuid()::text,'-',''),12));
 INSERT INTO public.fin_cuentas_financieras(id_tipo_cuenta_financiera,id_moneda,codigo,nombre,entidad_financiera,numero_cuenta,cci,titular,permite_ingresos,permite_egresos,observaciones,activo,id_usuario_registro)
 VALUES(v_tipo,v_moneda,v_codigo,v_nombre,v_entidad,nullif(v_numero,''),NULL,v_titular,true,false,'Cuenta receptora autorizada por Gerencia.',true,p_actor)
 RETURNING id_cuenta_financiera INTO v_id;
 v_ultimos:=CASE WHEN p_tipo='CAJA' THEN '----' ELSE right(v_numero,4) END;
 INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
 VALUES(v_id,p_actor,'CREACION_CUENTA',v_codigo,p_tipo,p_moneda,v_ultimos);
 RETURN jsonb_build_object('idCuenta',v_id,'codigo',v_codigo,'nombre',v_nombre,'banco',v_entidad,'tipo',p_tipo,
 'terminaEn',CASE WHEN p_tipo='CAJA' THEN NULL ELSE v_ultimos::text END,'moneda',p_moneda,'auditoriaRegistrada',true);
END $function$
 OR v_numero ~ '^([0-9])\1+
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Identificación, tipo, moneda o número inválidos; no se aceptan datos ficticios.'; END IF;
 SELECT id_tipo_cuenta_financiera INTO STRICT v_tipo FROM public.cfg_tipos_cuenta_financiera WHERE codigo=p_tipo AND activo;
 SELECT id_moneda INTO STRICT v_moneda FROM public.cfg_monedas WHERE codigo=p_moneda AND activo;
 -- Serializar duplicados de caja por ubicación/nombre/moneda y de billetera por número real.
 PERFORM pg_advisory_xact_lock(hashtextextended(CASE WHEN p_tipo='CAJA' THEN 'FIN_CAJA:'||lower(v_nombre)||':'||lower(v_entidad)||':'||p_moneda ELSE 'FIN_CUENTA_RECEP:'||v_numero END,0));
 IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE
  (p_tipo='CAJA' AND c.id_tipo_cuenta_financiera=v_tipo AND c.id_moneda=v_moneda AND lower(c.nombre)=lower(v_nombre) AND lower(coalesce(c.entidad_financiera,''))=lower(v_entidad))
  OR (p_tipo='BILLETERA_DIGITAL' AND regexp_replace(coalesce(c.numero_cuenta,''),'[[:space:]-]','','g')=v_numero))
 THEN RAISE EXCEPTION 'CUENTA_EXISTENTE|La cuenta receptora ya está registrada.'; END IF;
 v_codigo:='FIN-REC-'||upper(left(replace(gen_random_uuid()::text,'-',''),12));
 INSERT INTO public.fin_cuentas_financieras(id_tipo_cuenta_financiera,id_moneda,codigo,nombre,entidad_financiera,numero_cuenta,cci,titular,permite_ingresos,permite_egresos,observaciones,activo,id_usuario_registro)
 VALUES(v_tipo,v_moneda,v_codigo,v_nombre,v_entidad,nullif(v_numero,''),NULL,v_titular,true,false,'Cuenta receptora autorizada por Gerencia.',true,p_actor)
 RETURNING id_cuenta_financiera INTO v_id;
 v_ultimos:=CASE WHEN p_tipo='CAJA' THEN '----' ELSE right(v_numero,4) END;
 INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
 VALUES(v_id,p_actor,'CREACION_CUENTA',v_codigo,p_tipo,p_moneda,v_ultimos);
 RETURN jsonb_build_object('idCuenta',v_id,'codigo',v_codigo,'nombre',v_nombre,'banco',v_entidad,'tipo',p_tipo,
 'terminaEn',CASE WHEN p_tipo='CAJA' THEN NULL ELSE v_ultimos::text END,'moneda',p_moneda,'auditoriaRegistrada',true);
END $function$
))
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Identificación, tipo, moneda o número inválidos; no se aceptan datos ficticios.'; END IF;
 SELECT id_tipo_cuenta_financiera INTO STRICT v_tipo FROM public.cfg_tipos_cuenta_financiera WHERE codigo=p_tipo AND activo;
 SELECT id_moneda INTO STRICT v_moneda FROM public.cfg_monedas WHERE codigo=p_moneda AND activo;
 -- Serializar duplicados de caja por ubicación/nombre/moneda y de billetera por número real.
 PERFORM pg_advisory_xact_lock(hashtextextended(CASE WHEN p_tipo='CAJA' THEN 'FIN_CAJA:'||lower(v_nombre)||':'||lower(v_entidad)||':'||p_moneda ELSE 'FIN_CUENTA_RECEP:'||v_numero END,0));
 IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE
  (p_tipo='CAJA' AND c.id_tipo_cuenta_financiera=v_tipo AND c.id_moneda=v_moneda AND lower(c.nombre)=lower(v_nombre) AND lower(coalesce(c.entidad_financiera,''))=lower(v_entidad))
  OR (p_tipo='BILLETERA_DIGITAL' AND regexp_replace(coalesce(c.numero_cuenta,''),'[[:space:]-]','','g')=v_numero))
 THEN RAISE EXCEPTION 'CUENTA_EXISTENTE|La cuenta receptora ya está registrada.'; END IF;
 v_codigo:='FIN-REC-'||upper(left(replace(gen_random_uuid()::text,'-',''),12));
 INSERT INTO public.fin_cuentas_financieras(id_tipo_cuenta_financiera,id_moneda,codigo,nombre,entidad_financiera,numero_cuenta,cci,titular,permite_ingresos,permite_egresos,observaciones,activo,id_usuario_registro)
 VALUES(v_tipo,v_moneda,v_codigo,v_nombre,v_entidad,nullif(v_numero,''),NULL,v_titular,true,false,'Cuenta receptora autorizada por Gerencia.',true,p_actor)
 RETURNING id_cuenta_financiera INTO v_id;
 v_ultimos:=CASE WHEN p_tipo='CAJA' THEN '----' ELSE right(v_numero,4) END;
 INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
 VALUES(v_id,p_actor,'CREACION_CUENTA',v_codigo,p_tipo,p_moneda,v_ultimos);
 RETURN jsonb_build_object('idCuenta',v_id,'codigo',v_codigo,'nombre',v_nombre,'banco',v_entidad,'tipo',p_tipo,
 'terminaEn',CASE WHEN p_tipo='CAJA' THEN NULL ELSE v_ultimos::text END,'moneda',p_moneda,'auditoriaRegistrada',true);
END $function$;
COMMIT;
