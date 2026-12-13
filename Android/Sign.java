import com.android.apksig.*;
import java.security.*;
import java.security.cert.X509Certificate;
import java.util.*;
import java.io.*;
public class Sign {
 public static void main(String[] args) throws Exception {
    char[] pass=System.getenv("SIGNPASS").toCharArray();
    KeyStore ks=KeyStore.getInstance("PKCS12");
    try(InputStream i=new FileInputStream(args[0])){ks.load(i,pass);}
    X509Certificate cert=(X509Certificate)ks.getCertificate("jianshan");
    ApkSigner.SignerConfig sc=new ApkSigner.SignerConfig.Builder("jianshan",(PrivateKey)ks.getKey("jianshan",pass),Collections.singletonList(cert)).build();
    File out=new File(args[2]);
    new ApkSigner.Builder(Collections.singletonList(sc)).setInputApk(new File(args[1])).setOutputApk(out).setV1SigningEnabled(true).setV2SigningEnabled(true).setV3SigningEnabled(true).setV4SigningEnabled(false).setAlignmentPreserved(false).build().sign();
    ApkVerifier.Result r=new ApkVerifier.Builder(out).build().verify();
    System.out.println("Verified="+r.isVerified()+" v1="+r.isVerifiedUsingV1Scheme()+" v2="+r.isVerifiedUsingV2Scheme()+" v3="+r.isVerifiedUsingV3Scheme()+" "+r.getErrors());
    if(!r.isVerified()||!r.isVerifiedUsingV2Scheme()||!cert.equals(r.getSignerCertificates().get(0)))throw new IOException("verification failed");
 }
}
