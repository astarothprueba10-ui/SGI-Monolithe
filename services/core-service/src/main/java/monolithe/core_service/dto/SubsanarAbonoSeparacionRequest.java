package monolithe.core_service.dto;
import jakarta.validation.constraints.*;
public record SubsanarAbonoSeparacionRequest(
 @Size(max=500) String claveArchivo,
 @Size(max=255) String nombreArchivo,
 @Pattern(regexp="application/pdf|image/jpeg|image/png|image/webp") String tipoMime,
 @Min(1) @Max(5242880) Long tamanioBytes,
 @Pattern(regexp="[0-9a-fA-F]{64}") String hashSha256,
 @NotNull @Positive Long idCuentaFinanciera,
 @NotBlank @Pattern(regexp="[0-9]{4}-[0-9]{2}-[0-9]{2}") String fechaOperacion,
 @Size(max=80) String numeroOperacion,
 Boolean conservarComprobante
) {
 public SubsanarAbonoSeparacionRequest(String claveArchivo,String nombreArchivo,String tipoMime,Long tamanioBytes,String hashSha256) {
  this(claveArchivo,nombreArchivo,tipoMime,tamanioBytes,hashSha256,null,null,null,false);
 }
}