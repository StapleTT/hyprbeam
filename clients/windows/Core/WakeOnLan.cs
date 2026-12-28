using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Hyprbeam.Core;

/// <summary>Wakes a host that is asleep, with a magic packet for its network card.</summary>
public static class WakeOnLan {
  /// <summary>One magic packet for each card.</summary>
  /// <param name="cards">Hardware addresses as the host tells them, with a space between them. Whatever is none is left out.</param>
  public static List<byte[]> Packets(string? cards) {
    List<byte[]> packets = [];
    foreach (var card in (cards ?? "").Split(' ')) {
      if (!PhysicalAddress.TryParse(card, out var address) || address.GetAddressBytes() is not { Length: 6 } bytes) continue;
      packets.Add([.. Enumerable.Repeat((byte)0xFF, 6), .. Enumerable.Repeat(bytes, 16).SelectMany(b => b)]);
    }
    return packets;
  }

  /// <summary>Highest address of a network, which reaches everybody there.</summary>
  public static IPAddress Broadcast(IPAddress address, IPAddress mask) =>
    new([.. address.GetAddressBytes().Zip(mask.GetAddressBytes(), (a, m) => (byte)(a | ~m))]);

  /// <summary>Send the packets to every network that this computer is on. Returns whether any could be sent.</summary>
  public static bool Send(string? cards) {
    var networks = NetworkInterface.GetAllNetworkInterfaces()
      .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
      .SelectMany(n => n.GetIPProperties().UnicastAddresses).Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
      .Select(a => Broadcast(a.Address, a.IPv4Mask)).Distinct().ToList();
    using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp) { EnableBroadcast = true };
    var sent = false;
    foreach (var packet in Packets(cards)) {
      foreach (var network in networks) {
        try {
          socket.SendTo(packet, new IPEndPoint(network, 9));
          sent = true;
        } catch (SocketException) {
          // Another network may still work.
        }
      }
    }
    return sent;
  }
}
