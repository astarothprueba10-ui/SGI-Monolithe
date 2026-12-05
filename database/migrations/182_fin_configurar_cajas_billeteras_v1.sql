-- 182: configuración auditada de cuentas receptoras no bancarias, sin crear cuentas reales en la migración.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(
 p_actor bigint,p_tipo varchar,p_nombre varchar,p_entidad varchar,p_titular varchar,p_numero varchar,p_moneda varchar
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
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
 OR (p_tipo='BILLETERA_DIGITAL' AND (v_numero !~ '^[0-9]{9,30}$' OR v_numero ~ '^([0-9])\1+$'))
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
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(bigint,varchar,varchar,varchar,varchar,varchar,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(bigint,varchar,varchar,varchar,varchar,varchar,varchar) TO sigi_app_user,sgi_backend_user;
COMMIT;
