import MicroAstraCore
public enum EngineBridge {
    public static var abiVersion: UInt32 { ma_abi_version() }
    public static var capabilityFlags: UInt64 {
        var flags: UInt64 = 0
        return ma_query_capabilities(ma_abi_version(), &flags) == 0 ? flags : 0
    }
}
