using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

namespace RdpRadar
{
    public sealed class Host
    {
        public string Address { get; set; }
        public string Name { get; set; }
        public int Port { get; set; }
    }

    public sealed class Scanner
    {
        private readonly CancellationTokenSource cancellation = new CancellationTokenSource();
        private int completed;
        public int Completed => Volatile.Read(ref completed);
        public int Total { get; private set; }
        public ConcurrentQueue<Host> Results { get; } = new ConcurrentQueue<Host>();
        public Task Completion { get; private set; } = Task.CompletedTask;
        public bool IsCancelled => cancellation.IsCancellationRequested;
        public string[] Addresses { get; private set; } = Array.Empty<string>();

        public static string[] Expand(string cidr)
        {
            var parts = cidr.Trim().Split('/');
            IPAddress address;
            int prefix;
            if (parts.Length != 2 || !IPAddress.TryParse(parts[0], out address) ||
                address.AddressFamily != AddressFamily.InterNetwork ||
                !int.TryParse(parts[1], out prefix) || prefix < 20 || prefix > 32)
                throw new ArgumentException("Saisissez un réseau IPv4 /20 à /32, par exemple 192.168.1.0/24 (4094 hôtes maximum).");
            var bytes = address.GetAddressBytes();
            uint value = ((uint)bytes[0] << 24) | ((uint)bytes[1] << 16) | ((uint)bytes[2] << 8) | bytes[3];
            uint mask = uint.MaxValue << (32 - prefix);
            uint network = value & mask;
            uint count = 1u << (32 - prefix);
            uint first = prefix <= 30 ? 1u : 0u;
            uint last = prefix <= 30 ? count - 1u : count;
            var hosts = new List<string>();
            for (uint i = first; i < last; i++)
            {
                uint ip = network + i;
                hosts.Add($"{ip >> 24}.{(ip >> 16) & 255}.{(ip >> 8) & 255}.{ip & 255}");
            }
            return hosts.ToArray();
        }

        public void Start(string cidr, int port, int timeout, int concurrency)
        {
            if (port < 1 || port > 65535) throw new ArgumentException("Le port doit être compris entre 1 et 65535.");
            if (timeout < 100 || timeout > 10000 || concurrency < 1 || concurrency > 128)
                throw new ArgumentException("Paramètres de scan invalides.");
            Addresses = Expand(cidr);
            Total = Addresses.Length;
            Completion = Task.Run(async () =>
            {
                using (var gate = new SemaphoreSlim(concurrency))
                {
                    var tasks = new List<Task>();
                    try
                    {
                        foreach (var ip in Addresses)
                        {
                            await gate.WaitAsync(cancellation.Token).ConfigureAwait(false);
                            tasks.Add(Probe(ip, port, timeout, gate));
                        }
                    }
                    catch (OperationCanceledException) { }
                    await Task.WhenAll(tasks).ConfigureAwait(false);
                }
            });
        }

        private async Task Probe(string ip, int port, int timeout, SemaphoreSlim gate)
        {
            try
            {
                using (var client = new TcpClient(AddressFamily.InterNetwork))
                using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation.Token))
                {
                    deadline.CancelAfter(timeout);
                    await client.ConnectAsync(IPAddress.Parse(ip), port, deadline.Token).ConfigureAwait(false);
                    string name = ip;
                    try
                    {
                        using (var dnsDeadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation.Token))
                        {
                            dnsDeadline.CancelAfter(500);
                            var entry = await Dns.GetHostEntryAsync(ip, AddressFamily.InterNetwork, dnsDeadline.Token).ConfigureAwait(false);
                            name = entry.HostName;
                        }
                    }
                    catch (SocketException) { }
                    catch (OperationCanceledException) { }
                    if (!cancellation.IsCancellationRequested)
                        Results.Enqueue(new Host { Address = ip, Port = port, Name = name });
                }
            }
            catch (SocketException) { }
            catch (OperationCanceledException) { }
            finally { Interlocked.Increment(ref completed); gate.Release(); }
        }

        public void Cancel() => cancellation.Cancel();
    }
}
