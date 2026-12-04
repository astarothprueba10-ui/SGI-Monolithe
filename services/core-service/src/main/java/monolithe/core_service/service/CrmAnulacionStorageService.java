
package monolithe.core_service.service;

import java.net.URI;
import java.util.Map;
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

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;

@Service
public class CrmAnulacionStorageService {

    private static final String BUCKET = "anulaciones-legales-private";
    private static final long MAX_BYTES = 10485760L;

    private final CrmVentaService ventaService;
    private final RestClient restClient;
    private final JsonMapper jsonMapper;
    private final String supabaseUrl;
    private final String secretKey;

    public CrmAnulacionStorageService(
            CrmVentaService ventaService,
            JsonMapper jsonMapper,
            @Value("${SUPABASE_URL:}") String supabaseUrl,
            @Value("${SUPABASE_SECRET_KEY:}") String secretKey) {

        this.ventaService = ventaService;
        this.jsonMapper = jsonMapper;
        this.restClient = RestClient.create();
        this.supabaseUrl = supabaseUrl;
        this.secretKey = secretKey;
    }

    public CrmContratoStorageService.EnlaceCargaPdf prepararCarga(Long actor, Long idSolicitud) {
        return prepararCarga(actor,idSolicitud,"application/pdf");
    }

    public CrmContratoStorageService.EnlaceCargaPdf prepararCarga(
            Long actor, Long idSolicitud, String mime) {
        String extension = switch (mime == null ? "" : mime) {
            case "application/pdf" -> ".pdf";
            case "image/jpeg" -> ".jpg";
            case "image/png" -> ".png";
            case "image/webp" -> ".webp";
            default -> throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Formato de documento no permitido.");
        };

        if (idSolicitud == null || idSolicitud <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de solicitud inválido.");
        }

        JsonNode autorizacion = ventaService.autorizarCargaEvidenciaLegal(
                actor, idSolicitud);

        String prefijo = "expedientes/" + idSolicitud + "/";

        if (!autorizacion.path("autorizado").asBoolean(false)
                || autorizacion.path("idSolicitud").asLong(0L) != idSolicitud
                || !BUCKET.equals(
                        autorizacion.path("bucket").asString(""))
                || !prefijo.equals(
                        autorizacion.path("prefijo").asString(""))
                || !"application/pdf".equals(
                        autorizacion.path("tipoMime").asString(""))
                || autorizacion.path("maxBytes").asLong(0L) != MAX_BYTES) {

            throw new ResponseStatusException(
                    HttpStatus.FORBIDDEN,
                    "Carga de evidencia legal no autorizada.");
        }

        if (supabaseUrl == null || supabaseUrl.isBlank()
                || secretKey == null || secretKey.isBlank()) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Storage no está configurado.");
        }

        String base = supabaseUrl.trim().replaceAll("/+$", "");

        URI servidor;

        try {
            servidor = URI.create(base);
        } catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "URL de Storage inválida.", ex);
        }

        if (!"https".equalsIgnoreCase(servidor.getScheme())
                || servidor.getHost() == null
                || !servidor.getHost().endsWith(".supabase.co")
                || servidor.getUserInfo() != null
                || servidor.getPort() != -1
                || servidor.getRawQuery() != null
                || servidor.getRawFragment() != null
                || (servidor.getRawPath() != null
                        && !servidor.getRawPath().isEmpty())) {

            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Servidor de Storage no autorizado.");
        }

        String claveArchivo = prefijo + UUID.randomUUID() + extension;

        String ruta = "/object/upload/sign/"
                + BUCKET + "/" + claveArchivo;

        String storageBase = base + "/storage/v1";

        final String respuesta;

        try {
            respuesta = restClient.post()
                    .uri(storageBase + ruta)
                    .header("apikey", secretKey)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(Map.of())
                    .retrieve()
                    .body(String.class);

        } catch (RestClientException ex) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "No se pudo generar el enlace privado.",
                    ex);
        }

        try {
            if (respuesta == null || respuesta.isBlank()) {
                throw new IllegalStateException(
                        "Respuesta vacía de Storage.");
            }

            JsonNode json = jsonMapper.readTree(respuesta);

            String rutaFirmada = json.path("url").asString("");

            URI enlace = URI.create(rutaFirmada);

            String consulta = enlace.getRawQuery();

            if (enlace.isAbsolute()
                    || !ruta.equals(enlace.getRawPath())
                    || consulta == null
                    || !consulta.matches(
                            "token=[A-Za-z0-9._~%+-]+")
                    || enlace.getRawFragment() != null) {

                throw new IllegalStateException(
                        "Enlace firmado inválido.");
            }

            return new CrmContratoStorageService.EnlaceCargaPdf(
                    BUCKET,
                    claveArchivo,
                    storageBase + rutaFirmada,
                    mime,
                    MAX_BYTES,
                    7200);

        } catch (JacksonException
                | IllegalArgumentException
                | IllegalStateException ex) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "Storage devolvió una respuesta inválida.",
                    ex);
        }
    }

    public JsonNode registrarEvidenciaLegalVerificada(
            Long actor,
            Long idSolicitud,
            String tipoDocumento,
            String claveArchivo,
            String nombreOriginal) {

        JsonNode autorizacion = ventaService.autorizarCargaEvidenciaLegal(
                actor, idSolicitud);

        String prefijo = "expedientes/" + idSolicitud + "/";

        String patron = "^"
                + java.util.regex.Pattern.quote(prefijo)
                + "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-"
                + "[0-9a-f]{4}-[0-9a-f]{12}\\.(pdf|jpg|jpeg|png|webp)$";

        if (!autorizacion.path("autorizado").asBoolean(false)
                || !BUCKET.equals(
                        autorizacion.path("bucket").asString(""))
                || claveArchivo == null
                || !claveArchivo.matches(patron)) {

            throw new ResponseStatusException(
                    HttpStatus.FORBIDDEN,
                    "Evidencia legal no autorizada.");
        }

        if (supabaseUrl == null || supabaseUrl.isBlank()
                || secretKey == null || secretKey.isBlank()) {

            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Storage no está configurado.");
        }

        String base = supabaseUrl.trim().replaceAll("/+$", "");

        URI servidor;

        try {
            servidor = URI.create(base);
        } catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "URL de Storage inválida.", ex);
        }

        if (!"https".equalsIgnoreCase(servidor.getScheme())
                || servidor.getHost() == null
                || !servidor.getHost().endsWith(".supabase.co")
                || servidor.getUserInfo() != null
                || servidor.getPort() != -1
                || servidor.getRawQuery() != null
                || servidor.getRawFragment() != null
                || (servidor.getRawPath() != null
                        && !servidor.getRawPath().isEmpty())) {

            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Servidor de Storage no autorizado.");
        }

        String storageBase = base + "/storage/v1";
        String ruta = "/object/sign/" + BUCKET + "/"
                + claveArchivo;

        byte[] documento;

        try {
            String respuesta = restClient.post()
                    .uri(storageBase + ruta)
                    .header("apikey", secretKey)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(Map.of("expiresIn", 120))
                    .retrieve()
                    .body(String.class);

            if (respuesta == null || respuesta.isBlank()) {
                throw new IllegalStateException(
                        "Respuesta vacía de Storage.");
            }

            JsonNode json = jsonMapper.readTree(respuesta);

            String rutaFirmada = json.path("signedURL").asString("");

            URI enlace = URI.create(rutaFirmada);

            if (enlace.isAbsolute()
                    || !ruta.equals(enlace.getRawPath())
                    || enlace.getRawQuery() == null
                    || !enlace.getRawQuery().matches(
                            "token=[A-Za-z0-9._~%+-]+")
                    || enlace.getRawFragment() != null) {

                throw new IllegalStateException(
                        "Enlace de lectura inválido.");
            }

            documento = restClient.get()
                    .uri(storageBase + rutaFirmada)
                    .retrieve()
                    .body(byte[].class);

        } catch (RestClientException ex) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "No se pudo descargar el PDF legal.", ex);

        } catch (JacksonException
                | IllegalArgumentException
                | IllegalStateException ex) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "Storage devolvió una respuesta inválida.", ex);
        }

        if (!formatoValido(documento, claveArchivo) || !formatoValido(documento, nombreOriginal)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "El contenido no coincide con PDF, JPG, PNG o WebP, o supera 10 MB.");
        }

        String hashSha256;

        try {
            byte[] digest = MessageDigest
                    .getInstance("SHA-256")
                    .digest(documento);

            hashSha256 = HexFormat.of().formatHex(digest);

        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException(
                    "SHA-256 no disponible.", ex);
        }

        return ventaService.registrarEvidenciaLegal(
                actor,
                idSolicitud,
                tipoDocumento,
                claveArchivo,
                nombreOriginal,
                hashSha256);
    }

    public EnlaceLecturaEvidenciaLegal prepararLectura(
            Long actor, Long idSolicitud, Long idEvidencia) {

        JsonNode permiso = ventaService.autorizarLecturaEvidenciaLegal(
                actor, idSolicitud, idEvidencia);

        String clave = permiso.path("claveArchivo").asString("");
        String hashEsperado = permiso.path("hashSha256").asString("");
        long tamanioEsperado = permiso.path("tamanoBytes").asLong(0L);

        String patron = "^expedientes/" + idSolicitud
                + "/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-"
                + "[0-9a-f]{4}-[0-9a-f]{12}\\.(pdf|jpg|jpeg|png|webp)$";

        if (!permiso.path("autorizado").asBoolean(false)
                || permiso.path("idSolicitud").asLong(0L) != idSolicitud
                || permiso.path("idEvidencia").asLong(0L) != idEvidencia
                || !BUCKET.equals(permiso.path("bucket").asString(""))
                || !clave.matches(patron)
                || !hashEsperado.matches("[0-9a-f]{64}")
                || tamanioEsperado <= 0
                || tamanioEsperado > MAX_BYTES) {

            throw new ResponseStatusException(
                    HttpStatus.FORBIDDEN,
                    "Lectura de evidencia legal no autorizada.");
        }

        if (supabaseUrl == null || supabaseUrl.isBlank()
                || secretKey == null || secretKey.isBlank()) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Storage no está configurado.");
        }

        String base = supabaseUrl.trim().replaceAll("/+$", "");
        URI servidor;

        try {
            servidor = URI.create(base);
        } catch (IllegalArgumentException ex) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "URL de Storage inválida.", ex);
        }

        if (!"https".equalsIgnoreCase(servidor.getScheme())
                || servidor.getHost() == null
                || !servidor.getHost().endsWith(".supabase.co")
                || servidor.getUserInfo() != null
                || servidor.getPort() != -1
                || servidor.getRawQuery() != null
                || servidor.getRawFragment() != null
                || (servidor.getRawPath() != null
                        && !servidor.getRawPath().isEmpty())) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "Servidor de Storage no autorizado.");
        }

        String storageBase = base + "/storage/v1";
        String ruta = "/object/sign/" + BUCKET + "/" + clave;

        String rutaFirmada;
        byte[] documento;

        try {
            String respuesta = restClient.post()
                    .uri(storageBase + ruta)
                    .header("apikey", secretKey)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(Map.of("expiresIn", 120))
                    .retrieve()
                    .body(String.class);

            if (respuesta == null || respuesta.isBlank()) {
                throw new IllegalStateException("Respuesta vacía.");
            }

            JsonNode json = jsonMapper.readTree(respuesta);
            rutaFirmada = json.path("signedURL").asString("");

            URI enlace = URI.create(rutaFirmada);

            if (enlace.isAbsolute()
                    || !ruta.equals(enlace.getRawPath())
                    || enlace.getRawFragment() != null
                    || enlace.getRawQuery() == null
                    || !enlace.getRawQuery().matches(
                            "token=[A-Za-z0-9._~%+-]+")) {
                throw new IllegalStateException(
                        "Enlace privado inválido.");
            }

            documento = restClient.get()
                    .uri(storageBase + rutaFirmada)
                    .retrieve()
                    .body(byte[].class);

        } catch (RestClientException ex) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "No se pudo leer el PDF privado.", ex);

        } catch (JacksonException | IllegalArgumentException
                | IllegalStateException ex) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_GATEWAY,
                    "Storage devolvió una respuesta inválida.", ex);
        }

        if (documento == null || documento.length != tamanioEsperado || !formatoValido(documento, clave)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,"El archivo no coincide con el documento registrado.");
        }

        try {
            byte[] hashActual = MessageDigest
                    .getInstance("SHA-256")
                    .digest(documento);

            byte[] hashRegistrado = HexFormat.of()
                    .parseHex(hashEsperado);

            if (!MessageDigest.isEqual(hashActual, hashRegistrado)) {
                throw new ResponseStatusException(
                        HttpStatus.CONFLICT,
                        "La integridad del PDF legal no coincide.");
            }

        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException(
                    "SHA-256 no disponible.", ex);
        }

        return new EnlaceLecturaEvidenciaLegal(
                idSolicitud,
                idEvidencia,
                permiso.path("nombreOriginal").asString(""),
                storageBase + rutaFirmada,
                120);
    }

    private static boolean formatoValido(byte[] d, String nombre) {
        if(d==null || d.length<5 || d.length>MAX_BYTES || nombre==null) return false;
        String n=nombre.toLowerCase(java.util.Locale.ROOT);
        if(n.endsWith(".pdf")) return d[0]=='%'&&d[1]=='P'&&d[2]=='D'&&d[3]=='F'&&d[4]=='-';
        if(n.endsWith(".jpg")||n.endsWith(".jpeg")) return d.length>=4&&(d[0]&255)==255&&(d[1]&255)==216&&(d[2]&255)==255;
        if(n.endsWith(".png")) return d.length>=8&&(d[0]&255)==137&&d[1]=='P'&&d[2]=='N'&&d[3]=='G'&&d[4]==13&&d[5]==10&&d[6]==26&&d[7]==10;
        return n.endsWith(".webp")&&d.length>=12&&d[0]=='R'&&d[1]=='I'&&d[2]=='F'&&d[3]=='F'&&d[8]=='W'&&d[9]=='E'&&d[10]=='B'&&d[11]=='P';
    }

    public JsonNode eliminarEvidencia(Long actor,Long idSolicitud,Long idEvidencia) {
        if(supabaseUrl==null||supabaseUrl.isBlank()||secretKey==null||secretKey.isBlank())
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Storage no está configurado.");
        String base=supabaseUrl.trim().replaceAll("/+$","");
        URI servidor=URI.create(base);
        if(!"https".equalsIgnoreCase(servidor.getScheme())||servidor.getHost()==null||!servidor.getHost().endsWith(".supabase.co")||servidor.getUserInfo()!=null||servidor.getPort()!=-1||servidor.getRawQuery()!=null||servidor.getRawFragment()!=null||!servidor.getRawPath().isEmpty())
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Servidor de Storage no autorizado.");
        JsonNode permiso=ventaService.eliminarEvidenciaAnulacion(actor,idSolicitud,idEvidencia,false);
        String clave=permiso.path("claveArchivo").asString("");
        if(!permiso.path("autorizado").asBoolean(false)||!BUCKET.equals(permiso.path("bucket").asString(""))||
           !clave.matches("^expedientes/"+idSolicitud+"/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.(pdf|jpg|jpeg|png|webp)$"))
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Eliminación no autorizada.");
        try {
            restClient.method(org.springframework.http.HttpMethod.DELETE)
                .uri(base+"/storage/v1/object/"+BUCKET)
                .header("apikey",secretKey).contentType(MediaType.APPLICATION_JSON)
                .body(Map.of("prefixes",java.util.List.of(clave))).retrieve().toBodilessEntity();
        } catch(RestClientException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,"No se completó la eliminación en Storage. Reintente con la papelera.",ex);
        }
        return ventaService.eliminarEvidenciaAnulacion(actor,idSolicitud,idEvidencia,true);
    }

    public record EnlaceLecturaEvidenciaLegal(
            Long idSolicitud,
            Long idEvidencia,
            String nombreOriginal,
            String urlLectura,
            int expiresInSeconds) {
    }
}
