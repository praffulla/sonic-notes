#!/bin/bash
mkdir -p ~/sonic-lab
{
  echo "=== Baseline taken: $(date) ==="
  echo "--- Containers ---";        docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}'
  echo "--- Images ---";            docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}'
  echo "--- Network interfaces ---"; ip -brief link
  echo "--- Network namespaces ---"; ip netns list
  echo "--- Kernel modules (psample/drop_monitor) ---"; lsmod | grep -E 'psample|drop_monitor' || echo none
  echo "--- Hugepages ---";         grep -i hugepages_total /proc/meminfo
  echo "--- Disk ---";              df -h /
  echo "--- Memory ---";            free -h
} > ~/sonic-lab/baseline.txt
cat ~/sonic-lab/baseline.txt
