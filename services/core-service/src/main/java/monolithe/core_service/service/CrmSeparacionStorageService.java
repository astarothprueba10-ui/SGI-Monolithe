package monolithe.core_service.service;

import java.net.URI;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientException;
import org.springframework.web.server.ResponseStatusException;

import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import monolithe.core_service.dto.EnlaceCargaVoucherResponse;
import monolithe.core_service.dto.EnlaceCargaVoucherCuotaResponse;
import monolithe.core_service.dto.PrepararCargaVoucherCuotaRequest;
import monolithe.core_service.dto.PrepararCargaVoucherInicialRequest;
import monolithe.core_service.dto.EnlaceLecturaVoucherResponse;
import monolithe.core_service.dto.PrepararCargaVoucherSeparacionRequest;
import monolithe.core_service.dto.PrepararCargaVoucherVentaRequest;
import monolithe.core_service.dto.FormalizarVentaCrmRequest;

@Service
public class CrmSeparacionStorageService {

    private static final String BUCKET = "vouchers-separacion-private";
    private static final String BUCKET_VENTAS = "vouchers-ventas-private";
    private static final long MAX_BYTES = 5242880L;
    private static final int EXPIRY_SECONDS = 300;
    private static final Set<String> MIMES_PERMITIDOS = Set.of(
            "application/pdf", "image/jpeg", "image/png", "image/webp");

    private final CrmVentaService ventaService;
    private final RestClient restClient;
    private final JsonMapper jsonMapper;
    private final String storageBaseUrl;
    private final String serviceRoleKey;

    public CrmSeparacionStorageService(
            CrmVentaService ventaService,
            JsonMapper jsonMapper,
            @Value("${supabase.storage.url:${SUPABASE_URL:}}") String storageUrl,
            @Value("${supabase.storage.service-role-key:${SUPABASE_SECRET_KEY:}}") String key) {
        this.ventaService = ventaService;
        this.restClient = RestClient.create();
        this.jsonMapper = jsonMapper;
        this.storageBaseUrl = storageUrl != null ? storageUrl.trim().replaceAll("/+$", "") : "";
        this.serviceRoleKey = key != null ? key.trim() : "";
    }

    public Map<String,Object> prepararCobroCuotas(Long actor,JsonNode request) {
        JsonNode pre=ventaService.prepararCobroCuotas(actor,request);
        JsonNode archivos=pre.path("archivos");
        if(!archivos.isArray()||archivos.size()<1||archivos.size()>8)
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,"Carga múltiple inválida.");
        java.util.List<EnlaceCargaVoucherCuotaResponse> firmas=new java.util.ArrayList<>();
        for(int i=0;i<archivos.size();i++){
            JsonNode archivo=archivos.get(i);
            firmas.add(firmarCargaFinanciada(archivo,archivo.path("tipoMime").asString("")));
        }
        return Map.of("idCarga",pre.path("idCarga").asString(""),"archivos",firmas);
    }

    public EnlaceLecturaVoucherResponse prepararLecturaArchivoCuotas(Long actor,Long voucher,UUID archivo) {
        return firmarComprobanteVenta(ventaService.rutaArchivoCobroCuotas(actor,voucher,archivo));
    }

    /** 5.3.2: reserva una carga vinculada a venta/cuota y después firma
     * exclusivamente la ruta emitida por PostgreSQL, nunca una ruta del navegador.
     * La firma de Supabase puede durar más; el registro vence a los 30 minutos.
     */
    public EnlaceCargaVoucherCuotaResponse prepararCargaCuota(
            Long actor,PrepararCargaVoucherCuotaRequest req) {
        if(actor==null||actor<=0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");
        }
        if(req==null||req.tipoMime()==null||!MIMES_PERMITIDOS.contains(req.tipoMime())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Formato de comprobante no permitido.");
        }
        JsonNode preautorizacion=ventaService.prepararCargaVoucherCuota(actor,req);
        return firmarCargaFinanciada(preautorizacion,req.tipoMime());
    }

    /** Comparte la firma privada del flujo de cuotas sin mezclar su origen SQL. */
    public EnlaceCargaVoucherCuotaResponse prepararCargaInicial(
            Long actor,PrepararCargaVoucherInicialRequest req) {
        if(actor==null||actor<=0)
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");
        if(req==null||req.tipoMime()==null||!MIMES_PERMITIDOS.contains(req.tipoMime()))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Formato no permitido.");
        return firmarCargaFinanciada(
            ventaService.prepararCargaVoucherInicial(actor,req),req.tipoMime());
    }

    public EnlaceCargaVoucherCuotaResponse prepararCargaSubsanacionComercial(Long actor,Long venta,UUID observacion,String nombre,String mime,Long tamano,String referencia,Long cuenta,java.time.LocalDate fecha) {
        if(mime==null||!MIMES_PERMITIDOS.contains(mime))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Formato no permitido.");
        var firma=firmarCargaFinanciada(ventaService.prepararSubsanacionComercial(actor,venta,observacion,nombre,mime,tamano,referencia,cuenta,fecha),mime);
        return new EnlaceCargaVoucherCuotaResponse(firma.idCarga(),firma.bucket(),firma.claveArchivo(),firma.urlCarga(),firma.tipoMime(),firma.maxBytes(),900);
    }

    /** Reutiliza URL firmada existente; la clave viene de SQL y no del navegador. */
    public EnlaceCargaVoucherCuotaResponse prepararCargaSubsanacionVenta(
            Long actor,Long idVenta,
            monolithe.core_service.dto.PrepararSubsanacionVentaRequest req) {
        if(actor==null||actor<=0||req==null||req.tipoMime()==null
                ||!MIMES_PERMITIDOS.contains(req.tipoMime()))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Solicitud de subsanación inválida.");
        var firma=firmarCargaFinanciada(
                ventaService.prepararSubsanacionVenta(actor,idVenta,req),req.tipoMime());
        // La autorización SQL vence a los 15 minutos, antes que otros tipos de carga.
        return new EnlaceCargaVoucherCuotaResponse(
                firma.idCarga(),firma.bucket(),firma.claveArchivo(),
                firma.urlCarga(),firma.tipoMime(),firma.maxBytes(),900);
    }

    /** 5.4.4: reutiliza firma Storage; la preautorización privada ocurre
     * previamente en PortalClienteService y está asociada al JWT.
     */
    public EnlaceCargaVoucherCuotaResponse firmarCargaPortal(
            JsonNode preautorizacion,String tipoMime) {
        if (preautorizacion == null || tipoMime == null
                || !MIMES_PERMITIDOS.contains(tipoMime)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Comprobante no permitido.");
        }
        return firmarCargaFinanciada(preautorizacion,tipoMime);
    }

    public EnlaceCargaVoucherCuotaResponse prepararCargaEvidenciaObservacion(Long actor,Long venta,
            monolithe.core_service.dto.PrepararEvidenciaObservacionRequest req) {
        var firma=firmarCargaFinanciada(ventaService.prepararEvidenciaObservacion(actor,venta,req),req.tipoMime(),true);
        return new EnlaceCargaVoucherCuotaResponse(firma.idCarga(),firma.bucket(),firma.claveArchivo(),firma.urlCarga(),firma.tipoMime(),firma.maxBytes(),900);
    }
    public EnlaceLecturaVoucherResponse prepararLecturaEvidenciaObservacion(Long actor,Long venta,UUID observacion) {
        return firmarComprobanteVenta(ventaService.rutaEvidenciaObservacion(actor,venta,observacion),true);
    }

    private EnlaceCargaVoucherCuotaResponse firmarCargaFinanciada(JsonNode preautorizacion,String tipoMime) {
        return firmarCargaFinanciada(preautorizacion,tipoMime,false);
    }
    private EnlaceCargaVoucherCuotaResponse firmarCargaFinanciada(
            JsonNode preautorizacion,String tipoMime,boolean observacion) {
        String bucket=preautorizacion.path("bucket").asString("");
        String clave=preautorizacion.path("claveArchivo").asString("");
        String mime=preautorizacion.path("tipoMime").asString("");
        String idCarga=preautorizacion.path("idCarga").asString("");
        if(!BUCKET_VENTAS.equals(bucket)
                ||!mime.equals(tipoMime)
                ||!clave.matches((observacion?"^ventas/observaciones/v-[0-9]+/":"^ventas/p-[0-9]+/l-[0-9]+/")+"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\.(pdf|jpg|png|webp)$")) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Referencia de carga inválida.");
        }
        String base=validarYResolverBase();
        String ruta="/object/upload/sign/"+BUCKET_VENTAS+"/"+clave;
        String respuesta=solicitarUrlCargaStorage(base+ruta);
        try {
            JsonNode json=jsonMapper.readTree(respuesta);
            String relativa=json.path("url").asString("");
            URI enlace=URI.create(relativa);
            if(enlace.isAbsolute()||!ruta.equals(enlace.getRawPath())
                    ||enlace.getRawQuery()==null
                    ||!enlace.getRawQuery().startsWith("token=")) {
                throw new IllegalStateException("URL firmada inesperada.");
            }
            return new EnlaceCargaVoucherCuotaResponse(
                java.util.UUID.fromString(idCarga),BUCKET_VENTAS,clave,
                base+relativa,mime,MAX_BYTES,1800);
        }catch(JacksonException|IllegalArgumentException|IllegalStateException ex){
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "No se pudo interpretar la carga firmada.",ex);
        }
    }

    public EnlaceCargaVoucherResponse prepararCarga(
            Long actor, PrepararCargaVoucherSeparacionRequest req) {
        validarSolicitudCarga(actor, req);
        ventaService.validarSeparacionPreviaCarga(actor, req.idProspecto(), req.idLote());
        String ext = resolverExtension(req.tipoMime());
        String clave = "separaciones/p-" + req.idProspecto() + "/l-" + req.idLote()
                + "/" + UUID.randomUUID() + "." + ext;
        String base = validarYResolverBase();
        String ruta = "/object/upload/sign/" + BUCKET + "/" + clave;
        String respuesta = solicitarUrlCargaStorage(base + ruta);
        return extraerEnlaceCarga(respuesta, clave, base, ruta, req.tipoMime());
    }

    public EnlaceCargaVoucherResponse prepararSubsanacionSeparacion(Long actor,Long reserva,Long voucher,String mime) {
        if(mime==null||!MIMES_PERMITIDOS.contains(mime))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Formato no permitido.");
        JsonNode ctx=ventaService.contextoSubsanacionSeparacion(actor,reserva,voucher);
        String clave="separaciones/p-"+ctx.path("idProspecto").asLong()+"/l-"+ctx.path("idLote").asLong()+"/"+UUID.randomUUID()+"."+resolverExtension(mime);
        String base=validarYResolverBase(),ruta="/object/upload/sign/"+BUCKET+"/"+clave;
        return extraerEnlaceCarga(solicitarUrlCargaStorage(base+ruta),clave,base,ruta,mime);
    }

    public void verificarSubsanacionSeparacion(Long actor,Long reserva,Long voucher,monolithe.core_service.dto.SubsanarAbonoSeparacionRequest req) {
        JsonNode ctx=ventaService.contextoSubsanacionSeparacion(actor,reserva,voucher);
        if(Boolean.TRUE.equals(req.conservarComprobante()))return; // SQL coteja el objeto original del mismo pago.
        if(req.claveArchivo()==null||req.nombreArchivo()==null||req.tipoMime()==null||req.tamanioBytes()==null||req.hashSha256()==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Adjunte el comprobante corregido o conserve el original.");
        String prefijo="separaciones/p-"+ctx.path("idProspecto").asLong()+"/l-"+ctx.path("idLote").asLong()+"/";
        String ext=resolverExtension(req.tipoMime());
        if(!req.claveArchivo().startsWith(prefijo)||!req.claveArchivo().substring(prefijo.length()).matches("[0-9a-fA-F-]{36}\\."+ext))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Ruta de comprobante inválida.");
        try {
            String hash=restClient.get().uri(validarYResolverBase()+"/object/authenticated/"+BUCKET+"/"+req.claveArchivo())
                .header("apikey",serviceRoleKey).header("Authorization","Bearer "+serviceRoleKey)
                .exchange((request,response)->{
                    if(!response.getStatusCode().is2xxSuccessful())throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Comprobante no disponible.");
                    byte[] bytes=response.getBody().readNBytes((int)MAX_BYTES+1);
                    if(bytes.length!=req.tamanioBytes()||bytes.length>MAX_BYTES)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Tamaño inválido.");
                    try{return java.util.HexFormat.of().formatHex(java.security.MessageDigest.getInstance("SHA-256").digest(bytes));}
                    catch(java.security.NoSuchAlgorithmException ex){throw new IllegalStateException(ex);}
                });
            if(hash==null||!hash.equalsIgnoreCase(req.hashSha256()))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Huella no válida.");
        } catch(RestClientException ex){throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,"No se pudo verificar el comprobante.",ex);}
    }

    /** Verifica el contenido del archivo real, no una huella aportada solamente por el navegador. */
    public void verificarComprobantesAcumulados(Long actor, monolithe.core_service.dto.RegistrarSeparacionAcumuladaRequest req) {
        if(actor==null||actor<=0||req==null||req.lotes()==null||req.lotes().isEmpty()||req.abonos()==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Solicitud de separación inválida.");
        Long principal=req.lotes().get(0).idLote();
        // Limita el alcance antes de acceder a Storage con credenciales del servidor.
        ventaService.validarSeparacionPreviaCarga(actor,req.idProspecto(),principal);
        String prefijo="separaciones/p-"+req.idProspecto()+"/l-"+principal+"/";
        var hashes=new java.util.HashSet<String>();
        for(var abono:req.abonos()) {
            String ext=resolverExtension(abono.tipoMime());
            if(abono.claveArchivo()==null||!abono.claveArchivo().startsWith(prefijo)||
                !abono.claveArchivo().substring(prefijo.length()).matches("[0-9a-fA-F-]{36}\\."+ext))
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Ruta de comprobante inválida.");
            try {
                String hash=restClient.get().uri(validarYResolverBase()+"/object/authenticated/"+BUCKET+"/"+abono.claveArchivo())
                    .header("apikey",serviceRoleKey).header("Authorization","Bearer "+serviceRoleKey)
                    .exchange((request,response)->{
                        if(!response.getStatusCode().is2xxSuccessful())
                            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"No se encontró el comprobante cargado.");
                        byte[] bytes=response.getBody().readNBytes((int)MAX_BYTES+1);
                        if(bytes.length!=abono.tamanioBytes()||bytes.length>MAX_BYTES)
                            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"El tamaño del comprobante no coincide.");
                        try{return java.util.HexFormat.of().formatHex(java.security.MessageDigest.getInstance("SHA-256").digest(bytes));}
                        catch(java.security.NoSuchAlgorithmException ex){throw new IllegalStateException(ex);}
                    });
                if(hash==null||!hash.equalsIgnoreCase(abono.hashSha256())||!hashes.add(hash))
                    throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Comprobante duplicado o huella no válida.");
            } catch(RestClientException ex) {
                throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,"No se pudo verificar el comprobante en Storage.",ex);
            }
        }
    }

    /** Ventas: genera URL de carga privada después de verificar lote, precio y cartera. */
    public EnlaceCargaVoucherResponse prepararCargaVenta(
            Long actor, PrepararCargaVoucherVentaRequest req) {
        if (actor == null || actor <= 0 || req == null || req.idProspecto() == null
                || req.idLote() == null || req.tipoMime() == null
                || !MIMES_PERMITIDOS.contains(req.tipoMime())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Solicitud de comprobante de venta invalida.");
        }
        JsonNode validacion = ventaService.validar(actor, new FormalizarVentaCrmRequest(
                req.idProspecto(), req.idLote(), req.modalidad(), req.montoTotal(),
                req.montoInicial(), req.numeroCuotas(), null, null, null, null));
        if (!validacion.path("elegible").asBoolean(false)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "El prospecto o lote no es elegible para la venta.");
        }
        String extension = resolverExtension(req.tipoMime());
        String clave = "ventas/p-" + req.idProspecto() + "/l-" + req.idLote()
                + "/" + UUID.randomUUID() + "." + extension;
        String base = validarYResolverBase();
        String ruta = "/object/upload/sign/" + BUCKET_VENTAS + "/" + clave;
        String respuesta = solicitarUrlCargaStorage(base + ruta);
        try {
            JsonNode json = jsonMapper.readTree(respuesta);
            String rutaFirmada = json.path("url").asString("");
            URI enlace = URI.create(rutaFirmada);
            if (enlace.isAbsolute() || !ruta.equals(enlace.getRawPath())
                    || enlace.getRawQuery() == null
                    || !enlace.getRawQuery().startsWith("token=")) {
                throw new IllegalStateException("Enlace de carga invalido.");
            }
            return new EnlaceCargaVoucherResponse(
                    BUCKET_VENTAS, clave, base + rutaFirmada,
                    req.tipoMime(), MAX_BYTES, EXPIRY_SECONDS);
        } catch (JacksonException | IllegalArgumentException | IllegalStateException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Storage devolvio un enlace de carga invalido.", ex);
        }
    }

    private void validarSolicitudCarga(Long actor, PrepararCargaVoucherSeparacionRequest req) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesion invalida.");
        }
        if (req == null || req.tipoMime() == null || !MIMES_PERMITIDOS.contains(req.tipoMime())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Formato de archivo no permitido.");
        }
    }

    private String solicitarUrlCargaStorage(String endpoint) {
        try {
            return restClient.post()
                    .uri(endpoint)
                    .header("apikey", serviceRoleKey)
                    .header("Authorization", "Bearer " + serviceRoleKey)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(Map.of())
                    .retrieve()
                    .body(String.class);
        } catch (RestClientException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "No fue posible generar enlace de carga de voucher.", ex);
        }
    }

    private EnlaceCargaVoucherResponse extraerEnlaceCarga(
            String raw, String clave, String base, String ruta, String mime) {
        try {
            JsonNode json = jsonMapper.readTree(raw);
            String rutaFirmada = json.path("url").asString("");
            URI enlace = URI.create(rutaFirmada);
            if (enlace.isAbsolute() || !ruta.equals(enlace.getRawPath())
                    || enlace.getRawQuery() == null || !enlace.getRawQuery().startsWith("token=")) {
                throw new IllegalStateException("Enlace firmado invalido.");
            }
            return new EnlaceCargaVoucherResponse(
                    BUCKET, clave, base + rutaFirmada, mime, MAX_BYTES, EXPIRY_SECONDS);
        } catch (JacksonException | IllegalArgumentException | IllegalStateException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Storage devolvio una respuesta invalida.", ex);
        }
    }

    public EnlaceLecturaVoucherResponse prepararLectura(Long actor, Long idVoucher) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesion invalida.");
        }
        return firmarReferencia(ventaService.obtenerRutaVoucher(actor, idVoucher));
    }

    /** Voucher de cuotas: valida en SQL permiso de Finanzas y existencia
     * física del archivo antes de emitir un enlace de lectura temporal. */
    public EnlaceLecturaVoucherResponse prepararLecturaVoucherCuota(
            Long actor, Long idVoucher) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesión inválida.");
        }
        JsonNode info = ventaService.obtenerRutaVoucherCuota(actor,idVoucher);
        String bucket=info.path("bucket").asString("");
        String clave=info.path("clave_archivo").asString("");
        String nombre=info.path("nombre_archivo").asString("");
        String mime=info.path("tipo_mime").asString("");
        if (!BUCKET_VENTAS.equals(bucket) || !clave.matches(
                "^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\.(pdf|jpg|png|webp)$")
                || (mime != null && !mime.isBlank() && !MIMES_PERMITIDOS.contains(mime))) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Referencia de comprobante de cuota inválida.");
        }
        String base=validarYResolverBase();
        String ruta="/object/sign/"+BUCKET_VENTAS+"/"+clave;
        String respuesta=solicitarUrlLecturaStorage(base+ruta);
        return extraerEnlaceLectura(respuesta,clave,base,nombre,mime,BUCKET_VENTAS);
    }

    /** Enlaces de lectura privados por venta y comprobante; alcance validado en PostgreSQL. */
    public EnlaceLecturaVoucherResponse prepararLecturaComprobanteVenta(
            Long actor, Long idVenta, Long idComprobante) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesion invalida.");
        }
        JsonNode info = ventaService.rutaComprobanteVenta(actor, idVenta, idComprobante);
        return firmarComprobanteVenta(info);
    }

    /** Finanzas tiene permiso propio; no se amplía el acceso comercial a otras carteras. */
    public EnlaceLecturaVoucherResponse prepararLecturaComprobanteVentaFinanzas(
            Long actor,Long idVenta,Long idComprobante) {
        if(actor==null||actor<=0)
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");
        return firmarComprobanteVenta(
                ventaService.rutaComprobanteVentaFinanzas(actor,idVenta,idComprobante));
    }

    /** La referencia proviene exclusivamente de la autorización SQL del portal. */
    public EnlaceLecturaVoucherResponse firmarLecturaPortal(JsonNode referenciaAutorizada) {
        return firmarComprobanteVenta(referenciaAutorizada);
    }
    private EnlaceLecturaVoucherResponse firmarComprobanteVenta(JsonNode info) {
        return firmarComprobanteVenta(info,false);
    }
    private EnlaceLecturaVoucherResponse firmarComprobanteVenta(JsonNode info,boolean observacion) {
        String bucket = info.path("bucket").asString("");
        String clave = info.path("clave_archivo").asString("");
        String nombre = info.path("nombre_archivo").asString("");
        String mime = info.path("tipo_mime").asString("");
        if (!BUCKET_VENTAS.equals(bucket)
                || !clave.matches((observacion?"^ventas/observaciones/v-[0-9]+/":"^ventas/p-[0-9]+/l-[0-9]+/")+"[0-9a-fA-F\\-]{36}\\.(pdf|jpg|png|webp)$")
                || !MIMES_PERMITIDOS.contains(mime)) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Referencia de comprobante de venta invalida.");
        }
        String base = validarYResolverBase();
        String ruta = "/object/sign/" + BUCKET_VENTAS + "/" + clave;
        String respuesta = solicitarUrlLecturaStorage(base + ruta);
        return extraerEnlaceLectura(respuesta, clave, base, nombre, mime, BUCKET_VENTAS);
    }

    /** Comprobante del detalle comercial; no requiere permisos de Finanzas. */
    public EnlaceLecturaVoucherResponse prepararLecturaPorReserva(Long actor, Long idReserva) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesion invalida.");
        }
        return firmarReferencia(ventaService.obtenerRutaComprobanteSeparacion(actor, idReserva));
    }

    public EnlaceLecturaVoucherResponse prepararLecturaPorReserva(Long actor,Long idReserva,Long idVoucher) {
        if(actor==null||actor<=0) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");
        return firmarReferencia(ventaService.obtenerRutaComprobanteSeparacion(actor,idReserva,idVoucher));
    }

    private EnlaceLecturaVoucherResponse firmarReferencia(JsonNode info) {
        String clave = info.path("clave_archivo").asString("");
        String bucket = info.path("bucket").asString("");
        String nombre = info.path("nombre_archivo").asString("");
        String mime = info.path("tipo_mime").asString("");
        validarReferenciaLectura(bucket, clave);
        String base = validarYResolverBase();
        String ruta = "/object/sign/" + BUCKET + "/" + clave;
        String respuesta = solicitarUrlLecturaStorage(base + ruta);
        return extraerEnlaceLectura(respuesta, clave, base, nombre, mime, BUCKET);
    }

    private void validarReferenciaLectura(String bucket, String clave) {
        String patron = "^separaciones/p-[0-9]+/l-[0-9]+/[0-9a-fA-F\\-]+\\.(pdf|jpeg|jpg|png|webp)$";
        if (!BUCKET.equals(bucket) || clave == null || !clave.matches(patron)) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Referencia de voucher no valida.");
        }
    }

    private String solicitarUrlLecturaStorage(String endpoint) {
        try {
            return restClient.post()
                    .uri(endpoint)
                    .header("apikey", serviceRoleKey)
                    .header("Authorization", "Bearer " + serviceRoleKey)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(Map.of("expiresIn", EXPIRY_SECONDS))
                    .retrieve()
                    .body(String.class);
        } catch (RestClientException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "No se pudo generar acceso temporal de lectura.", ex);
        }
    }

    private EnlaceLecturaVoucherResponse extraerEnlaceLectura(
            String raw, String clave, String base, String nombre, String mime, String bucket) {
        try {
            JsonNode json = jsonMapper.readTree(raw);
            String signedUrl = json.path("signedURL").asString("");
            if (signedUrl.isBlank() || !signedUrl.startsWith("/object/sign/")) {
                throw new IllegalStateException("Formato inesperado de URL firmada.");
            }
            String urlCompleta = base + signedUrl;
            return new EnlaceLecturaVoucherResponse(
                    bucket, clave, urlCompleta, nombre, mime, EXPIRY_SECONDS);
        } catch (JacksonException | IllegalStateException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,
                    "Error al interpretar enlace firmado de lectura.", ex);
        }
    }

    private String resolverExtension(String mime) {
        return switch (mime) {
            case "application/pdf" -> "pdf";
            case "image/png" -> "png";
            case "image/webp" -> "webp";
            default -> "jpg";
        };
    }

    private String validarYResolverBase() {
        if (storageBaseUrl.isBlank() || serviceRoleKey.isBlank()) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "Supabase Storage no esta configurado.");
        }
        return storageBaseUrl.endsWith("/storage/v1")
                ? storageBaseUrl
                : storageBaseUrl + "/storage/v1";
    }
}
